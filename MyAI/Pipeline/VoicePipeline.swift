import Foundation

/// 语音管道编排器 — 串联 VAD → ASR → LLM → TTS 全流程
/// 管理状态转换、打断逻辑、并发控制
final class VoicePipeline {
    private let audioEngine: AudioEngine
    private let vad: VADProcessor
    private let asr: ASREngine
    private let tts: TTSEngine
    private let llm: LLMClient
    private let conversation: ConversationManager
    private weak var appState: AppState?

    private var currentLLMTask: Task<Void, Never>?
    private var isSpeaking = false

    /// 从 AppState 快照配置值（必须在 @MainActor 上调用）
    struct ConfigSnapshot: Sendable {
        let vadBackend: String
        let vadThreshold: Double
        let vadMinSpeechDuration: Double
        let vadMinSilenceDuration: Double
        let vadSpeechThreshold: Double
        let asrBackend: String
        let asrLanguage: String
        let llmAPIFormat: String
        let llmEndpoint: String
        let llmModel: String
        let llmAPIKey: String
        let llmTemperature: Double
        let llmMaxTokens: Int
        let llmEnableThinking: Bool
        let llmSystemPrompt: String
        let ttsBackend: String
        let ttsSpeed: Double
        let ttsSpeakerId: Int

        @MainActor
        init(from state: AppState) {
            self.vadBackend = state.vadBackend
            self.vadThreshold = state.vadThreshold
            self.vadMinSpeechDuration = state.vadMinSpeechDuration
            self.vadMinSilenceDuration = state.vadMinSilenceDuration
            self.vadSpeechThreshold = state.vadSpeechThreshold
            self.asrBackend = state.asrBackend
            self.asrLanguage = state.asrLanguage
            self.llmAPIFormat = state.llmAPIFormat
            self.llmEndpoint = state.llmEndpoint
            self.llmModel = state.llmModel
            self.llmAPIKey = state.llmAPIKey
            self.llmTemperature = state.llmTemperature
            self.llmMaxTokens = state.llmMaxTokens
            self.llmEnableThinking = state.llmEnableThinking
            self.llmSystemPrompt = state.llmSystemPrompt
            self.ttsBackend = state.ttsBackend
            self.ttsSpeed = state.ttsSpeed
            self.ttsSpeakerId = state.ttsSpeakerId
        }
    }

    private var cachedConfig: ConfigSnapshot

    @MainActor
    init(appState: AppState) throws {
        self.appState = appState
        self.cachedConfig = ConfigSnapshot(from: appState)
        self.audioEngine = AudioEngine()

        // 从快照配置 VAD
        let vadConfig = VADProcessor.Config(
            threshold: Float(cachedConfig.vadThreshold),
            minSpeechDurationSeconds: Float(cachedConfig.vadMinSpeechDuration),
            minSilenceDurationSeconds: Float(cachedConfig.vadMinSilenceDuration),
            sampleRate: 16000,
            speechEnergyThreshold: Float(cachedConfig.vadSpeechThreshold)
        )
        self.vad = VADProcessor(config: vadConfig)
        self.asr = ASREngine()
        self.tts = TTSEngine()
        self.llm = LLMClient()
        self.conversation = ConversationManager()

        setupCallbacks()
        initializeModels()
    }

    /// 开始监听
    func startListening() {
        do {
            try audioEngine.startCapture()
            print("[Pipeline] 麦克风采集已启动")
            Task { @MainActor in
                appState?.isRecording = true
                appState?.status = .listening
                appState?.statusText = "录音中..."
            }
        } catch {
            print("[Pipeline] 麦克风启动失败: \(error)")
            Task { @MainActor in
                appState?.statusText = "麦克风启动失败: \(error.localizedDescription)"
            }
        }
    }

    /// 停止监听
    func stopListening() {
        audioEngine.stopCapture()
        print("[Pipeline] 停止录音，正在刷出 VAD 缓存...")
        Task { @MainActor in
            appState?.isRecording = false
            appState?.statusText = "处理中..."
        }
        // flush 是异步的（在 VAD 队列上执行），完成后再 reset
        vad.flush { [weak self] in
            self?.vad.reset()
            print("[Pipeline] VAD flush 完成并已 reset")
            Task { @MainActor in
                if self?.appState?.status == .listening {
                    self?.appState?.status = .idle
                }
            }
        }
    }

    /// 测试 LLM 连接 — 绕过音频，直接发消息
    func testLLM() {
        print("[Pipeline] === 测试 LLM 连接 ===")
        processWithLLM(userText: "你好，请用一句话介绍你自己")
    }

    // MARK: - Private Setup

    private func setupCallbacks() {
        // 音量级别 → UI
        audioEngine.onAudioLevel = { [weak self] level in
            Task { @MainActor in
                self?.appState?.audioLevel = level
            }
        }

        // 音频数据 → VAD
        audioEngine.onAudioBuffer = { [weak self] samples in
            self?.vad.process(samples: samples)
        }

        // VAD 状态变化 → 更新 UI
        vad.onStateChange = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .speech:
                    self?.appState?.status = .listening
                case .silence:
                    break // 等待 speechSegment 回调
                }
            }
        }

        // VAD 检测到完整语音段 → ASR → LLM → TTS
        vad.onSpeechSegment = { [weak self] samples in
            self?.handleSpeechSegment(samples)
        }
    }

    private func initializeModels() {
        let modelsDir = Self.modelsDirectory()
        let config = cachedConfig

        // --- VAD ---
        if config.vadBackend == VADBackend.sherpaOnnx.rawValue {
            do {
                let vadModelPath = (modelsDir as NSString).appendingPathComponent("vad/silero_vad.onnx")
                try vad.initialize(modelPath: vadModelPath)
                print("[Pipeline] VAD: Sherpa-ONNX 已加载")
            } catch {
                print("[Pipeline] VAD 模型加载失败，使用能量检测回退: \(error)")
            }
        } else {
            print("[Pipeline] VAD: 能量检测模式")
        }

        // --- ASR ---
        if config.asrBackend == ASRBackend.sherpaOnnx.rawValue {
            do {
                try asr.initialize(modelsDir: modelsDir)
                print("[Pipeline] ASR: Sherpa-ONNX 已加载")
            } catch {
                print("[Pipeline] ASR 模型加载失败，回退 Apple Speech: \(error)")
                asr.initializeAppleSpeech(language: config.asrLanguage)
            }
        } else {
            print("[Pipeline] ASR: Apple Speech")
            asr.initializeAppleSpeech(language: config.asrLanguage)
        }

        // --- TTS ---
        if config.ttsBackend == TTSBackend.sherpaOnnx.rawValue {
            do {
                try tts.initialize(modelsDir: modelsDir)
                print("[Pipeline] TTS: Sherpa-ONNX 已加载")
            } catch {
                print("[Pipeline] TTS 模型加载失败: \(error)")
            }
        } else if config.ttsBackend == TTSBackend.system.rawValue {
            tts.initializeSystemTTS()
            print("[Pipeline] TTS: 系统语音合成")
        } else {
            print("[Pipeline] TTS: 已关闭")
        }

        // --- LLM ---
        configureLLM()
    }

    /// 从 AppState 构建 LLM 配置并应用
    func configureLLM() {
        Task { @MainActor [weak self] in
            guard let self = self, let state = self.appState else { return }
            self.cachedConfig = ConfigSnapshot(from: state)
            let cfg = self.cachedConfig

            let apiFormat: LLMClient.APIFormat
            if state.llmAPIFormat == LLMAPIFormat.ollama.rawValue {
                apiFormat = .ollama
            } else {
                apiFormat = .openAI
            }

            let config = LLMClient.Config(
                endpoint: state.llmEndpoint,
                model: state.llmModel,
                apiFormat: apiFormat,
                apiKey: state.llmAPIKey.isEmpty ? nil : state.llmAPIKey,
                temperature: state.llmTemperature,
                maxTokens: state.llmMaxTokens,
                enableThinking: state.llmEnableThinking
            )
            self.llm.updateConfig(config)
            print("[Pipeline] LLM 配置: \(config.endpoint) model=\(config.model) format=\(state.llmAPIFormat)")
        }
    }

    // MARK: - Pipeline 核心流程

    private func handleSpeechSegment(_ samples: [Float]) {
        print("[Pipeline] === handleSpeechSegment: \(samples.count) samples ===")
        // 1. 打断当前播放/生成
        interruptCurrentResponse()

        // 2. ASR 识别（异步）
        Task { @MainActor in
            appState?.status = .thinking
            appState?.statusText = "正在识别语音..."
            appState?.currentTranscript = ""
        }

        asr.recognizeAsync(samples: samples) { [weak self] text in
            guard let self = self else { return }
            print("[Pipeline] ASR 识别结果: '\(text)'")
            guard !text.isEmpty else {
                print("[Pipeline] ⚠ ASR 返回空结果，跳过")
                return
            }

            Task { @MainActor in
                self.appState?.currentTranscript = text
                self.appState?.statusText = "正在思考..."
                self.appState?.addMessage(ChatMessage(role: .user, content: text))
            }

            // 3. LLM 生成 + TTS 播放
            print("[Pipeline] 开始调用 LLM...")
            self.processWithLLM(userText: text)
        }
    }

    private func processWithLLM(userText: String) {
        print("[Pipeline] processWithLLM: '\(userText)'")

        // 每次调用前重新读取 LLM 配置（支持动态修改设置）
        configureLLM()

        // 更新系统提示词
        let prompt = cachedConfig.llmSystemPrompt
        if !prompt.isEmpty {
            conversation.updateSystemPrompt(prompt)
        }

        currentLLMTask = Task.detached { [weak self] in
            guard let self = self else {
                print("[Pipeline] ⚠ self 已释放，中止 LLM")
                return
            }

            let messages = self.conversation.addUserMessage(userText)
            print("[Pipeline] 发送 \(messages.count) 条消息给 LLM")

            // 添加占位助手消息
            await MainActor.run {
                self.appState?.addMessage(ChatMessage(role: .assistant, content: ""))
                self.appState?.statusText = "LLM 生成中..."
            }

            var fullResponse = ""
            var sentenceBuffer = ""

            do {
                let stream = self.llm.chatStream(messages: messages)
                print("[Pipeline] LLM stream 获取成功，开始接收 tokens...")
                var tokenCount = 0

                for try await token in stream {
                    if Task.isCancelled { break }

                    fullResponse += token
                    sentenceBuffer += token
                    tokenCount += 1

                    if tokenCount == 1 {
                        print("[Pipeline] 收到第一个 token: '\(token)'")
                    }

                    // 更新 UI
                    let currentText = fullResponse
                    await MainActor.run {
                        self.appState?.updateLastAssistantMessage(currentText)
                    }

                    // 检查是否有完整句子可以送去 TTS
                    if let sentenceEnd = self.findSentenceEnd(sentenceBuffer) {
                        let sentence = String(sentenceBuffer[sentenceBuffer.startIndex..<sentenceEnd])
                        sentenceBuffer = String(sentenceBuffer[sentenceEnd...])

                        if !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            await MainActor.run {
                                self.appState?.status = .speaking
                            }
                            self.speakText(sentence)
                        }
                    }
                }

                // 处理剩余文本
                if !Task.isCancelled && !sentenceBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.speakText(sentenceBuffer)
                }

                self.conversation.addAssistantMessage(fullResponse)
                print("[Pipeline] LLM 完成，共 \(tokenCount) tokens")

            } catch {
                print("[Pipeline] ✗ LLM 错误: \(error)")
                if !Task.isCancelled {
                    let errorText = fullResponse + "\n[错误: \(error.localizedDescription)]"
                    await MainActor.run {
                        self.appState?.updateLastAssistantMessage(errorText)
                    }
                }
            }

            await MainActor.run {
                if self.appState?.isRecording == true {
                    self.appState?.status = .listening
                } else {
                    self.appState?.status = .idle
                }
            }
        }
    }

    private func speakText(_ text: String) {
        guard cachedConfig.ttsBackend != TTSBackend.disabled.rawValue else { return }

        if let result = tts.synthesize(text: text) {
            isSpeaking = true
            audioEngine.play(samples: result.samples, sampleRate: result.sampleRate) { [weak self] in
                self?.isSpeaking = false
            }
        } else {
            // System TTS (AVSpeechSynthesizer) — 不走 audioEngine
            tts.speakWithSystem(text: text)
        }
    }

    /// 打断当前 LLM 生成和 TTS 播放
    private func interruptCurrentResponse() {
        currentLLMTask?.cancel()
        currentLLMTask = nil
        llm.cancel()
        audioEngine.stopPlayback()
        tts.stopSystemTTS()
        isSpeaking = false
    }

    /// 查找句子结束位置（中文标点）
    private func findSentenceEnd(_ text: String) -> String.Index? {
        let terminators: [Character] = ["。", "？", "！", "；", "\n", "?", "!", ";"]
        for (index, char) in text.enumerated() {
            if terminators.contains(char) {
                return text.index(text.startIndex, offsetBy: index + 1)
            }
        }
        return nil
    }

    // MARK: - 模型目录

    static func modelsDirectory() -> String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let modelsDir = appSupport.appendingPathComponent("MyAI/models").path
        try? FileManager.default.createDirectory(atPath: modelsDir, withIntermediateDirectories: true)
        return modelsDir
    }
}
