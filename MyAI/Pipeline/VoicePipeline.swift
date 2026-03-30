import Foundation

/// 语音管道编排器 — 串联 VAD → ASR → LLM → TTS 全流程
/// 管理状态转换、打断逻辑、并发控制
/// 支持两种模式：
/// 1. 普通模式：检测静音后触发识别
/// 2. 全双工模式：持续监听，实时识别，打断自恢复
final class VoicePipeline: ObservableObject {
    private let audioEngine: AudioEngine
    private let vad: VADProcessor
    private let asr: ASREngine
    private let tts: TTSEngine
    private let llm: LLMClient
    private let conversation: ConversationManager
    private weak var appState: AppState?
    
    // 全双工流式 ASR
    private var streamingASR: StreamingASREngine?
    private var isDuplexMode = false
    
    private var currentLLMTask: Task<Void, Never>?
    private var isSpeaking = false
    private var pendingSentences: [String] = []
    private var memoryWarningObserver: NSObjectProtocol?

    /// 从 AppState 快照配置值（必须在 @MainActor 上调用）
    struct ConfigSnapshot: Sendable {
        let vadBackend: String
        let vadThreshold: Double
        let vadMinSpeechDuration: Double
        let vadMinSilenceDuration: Double
        let vadSpeechThreshold: Double
        let asrBackend: String
        let asrModelRepo: String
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
        let ttsModelRepo: String
        let ttsSpeed: Double
        let ttsSpeakerId: Int
        let ttsVoice: String
        let isTalkMode: Bool  // 全双工模式

        @MainActor
        init(from state: AppState) {
            self.vadBackend = state.vadBackend
            self.vadThreshold = state.vadThreshold
            self.vadMinSpeechDuration = state.vadMinSpeechDuration
            self.vadMinSilenceDuration = state.vadMinSilenceDuration
            self.vadSpeechThreshold = state.vadSpeechThreshold
            self.asrBackend = state.asrBackend
            self.asrModelRepo = state.asrModelRepo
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
            self.ttsModelRepo = state.ttsModelRepo
            self.ttsSpeed = state.ttsSpeed
            self.ttsSpeakerId = state.ttsSpeakerId
            self.ttsVoice = state.ttsVoice
            self.isTalkMode = state.isTalkMode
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
        setupMemoryManagement()
    }
    
    /// 设置内存管理
    private func setupMemoryManagement() {
        // 启动内存监控
        MemoryManager.shared.startMonitoring()
        
        // 监听内存警告
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("NSApplicationLowMemory"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            print("[Pipeline] 收到系统内存警告，释放资源...")
            self?.releaseMemoryResources()
        }
        
        // 定期打印内存状态（每 60 秒）
        startMemoryStatusLogging()
    }
    
    /// 释放内存资源
    private func releaseMemoryResources() {
        print("[Pipeline] 释放内存资源...")
        
        // 清空待处理的句子
        pendingSentences.removeAll()
        
        // 清空 TTS 缓存
        tts.clearCache()
        
        // 清空对话历史（保留最近 1 轮）
        // conversation.clearHistory()  // 可选：极端情况下使用
        
        // 打印内存状态
        MemoryManager.shared.printMemoryStatus()
    }
    
    private func startMemoryStatusLogging() {
        // 每 60 秒打印一次内存状态
        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 60) { [weak self] in
            MemoryManager.shared.printMemoryStatus()
            self?.startMemoryStatusLogging()
        }
    }

    /// 开始监听
    func startListening() {
        // 直接从 AppState 读取全双工模式
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            self.isDuplexMode = self.appState?.isTalkMode == true
            print("[Pipeline] 开始监听 isDuplexMode=\(self.isDuplexMode)")
            
            if self.isDuplexMode {
                self.startDuplexMode()
            } else {
                do {
                    try self.audioEngine.startCapture()
                    print("[Pipeline] 麦克风采集已启动 (VAD 模式)")
                    
                    let talkMode = self.appState?.isTalkMode == true
                    self.vad.setTalkMode(talkMode)
                    
                    self.appState?.isRecording = true
                    self.appState?.status = .listening
                    self.appState?.statusText = talkMode ? "全双工对话中..." : "录音中..."
                } catch {
                    print("[Pipeline] 麦克风启动失败: \(error)")
                    self.appState?.statusText = "麦克风启动失败: \(error.localizedDescription)"
                }
            }
        }
    }
    
    /// 启动全双工模式
    private func startDuplexMode() {
        print("[Pipeline] 启动全双工流式模式...")
        
        // 初始化流式 ASR
        if streamingASR == nil {
            streamingASR = StreamingASREngine()
            streamingASR?.initialize(language: cachedConfig.asrLanguage)
        }
        
        // 设置音频采集回调
        audioEngine.onAudioBuffer = { [weak self] samples in
            self?.streamingASR?.appendAudioBuffer(samples)
        }
        
        // 设置识别结果回调（实时显示）
        streamingASR?.onResult = { [weak self] text, isFinal in
            guard let self = self else { return }
            
            DispatchQueue.main.async {
                self.appState?.currentTranscript = text
                
                // 如果用户说话了，打断当前 AI
                if self.isSpeaking && !text.isEmpty {
                    print("[Pipeline] 全双工模式：检测到用户说话，打断 AI")
                    self.interruptCurrentResponse()
                }
            }
        }
        
        // 设置用户讲完回调（基于静音检测）
        streamingASR?.onSpeechCompleted = { [weak self] text in
            guard let self = self, !text.isEmpty else { return }

            print("[Pipeline] 全双工模式：用户讲完 '\(text)'")

            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let isMutedValue = self.appState?.ttsMuted ?? false
                self.appState?.currentTranscript = ""
                self.handleDuplexUserInput(text, isMuted: isMutedValue)
            }
        }
        
        // 设置错误回调
        streamingASR?.onError = { [weak self] error in
            print("[Pipeline] 全双工 ASR 错误: \(error.localizedDescription)")
            // 自动重启
            self?.streamingASR?.restartListening()
        }
        
        // 启动音频采集
        do {
            try audioEngine.startCapture()
            print("[Pipeline] 麦克风采集已启动 (全双工模式)")
            
            // 启动流式 ASR
            streamingASR?.startListening()
            
            Task { @MainActor [weak self] in
                self?.appState?.isRecording = true
                self?.appState?.status = .listening
                self?.appState?.statusText = "全双工对话中..."
            }
            
        } catch {
            print("[Pipeline] 全双工模式启动失败: \(error)")
        }
    }
    
    /// 处理全双工模式的用户输入
    private func handleDuplexUserInput(_ text: String, isMuted: Bool) {
        guard !text.isEmpty else { return }

        print("[Pipeline] 处理全双工用户输入: '\(text)'")

        // 取消之前的 LLM 任务
        currentLLMTask?.cancel()

        Task { @MainActor [weak self] in
            self?.appState?.status = .thinking
            self?.appState?.statusText = "正在思考..."
            self?.appState?.addMessage(ChatMessage(role: .user, content: text))
        }

        let isMutedCopy = isMuted
        currentLLMTask = Task.detached { [weak self] in
            guard let self = self else { return }
            
            let messages = self.conversation.addUserMessage(text)
            print("[Pipeline] 发送 \(messages.count) 条消息给 LLM")
            
            await MainActor.run {
                self.appState?.addMessage(ChatMessage(role: .assistant, content: ""))
                self.appState?.statusText = "LLM 生成中..."
            }
            
            var fullResponse = ""
            var sentenceBuffer = ""
            
            do {
                let stream = self.llm.chatStream(messages: messages)
                var tokenCount = 0
                
                for try await token in stream {
                    if Task.isCancelled { break }
                    
                    let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    
                    fullResponse += token
                    sentenceBuffer += token
                    tokenCount += 1
                    
                    await MainActor.run {
                        self.appState?.updateLastAssistantMessage(fullResponse)
                    }
                    
                    // 检查是否有完整句子可以送 TTS
                    if let sentenceEnd = self.findSentenceEnd(sentenceBuffer) {
                        let sentence = String(sentenceBuffer[sentenceBuffer.startIndex..<sentenceEnd])
                        sentenceBuffer = String(sentenceBuffer[sentenceEnd...])

                        if !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            if isMutedCopy {
                                print("[Pipeline] TTS 静音模式，仅显示文字")
                            } else {
                                await MainActor.run {
                                    self.appState?.status = .speaking
                                }
                                await self.speakText(sentence, isMuted: false)
                            }
                        }
                    }
                }

                // 处理剩余的句子
                let remaining = sentenceBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !remaining.isEmpty && !Task.isCancelled {
                    if isMutedCopy {
                        print("[Pipeline] TTS 静音模式，跳过剩余文本")
                    } else {
                        await MainActor.run {
                            self.appState?.status = .speaking
                        }
                        await self.speakText(remaining, isMuted: false)
                    }
                }
                
                // 完成
                if !Task.isCancelled {
                    await MainActor.run {
                        self.appState?.status = .listening
                        self.appState?.statusText = "全双工对话中..."
                    }
                    
                    // 全双工模式：自动继续监听
                    if self.isDuplexMode {
                        print("[Pipeline] 全双工模式：回复完成，继续监听")
                        self.streamingASR?.restartListening()
                    }
                }
                
            } catch {
                print("[Pipeline] LLM 错误: \(error)")
                await MainActor.run {
                    self.appState?.status = .listening
                    self.appState?.statusText = "全双工对话中..."
                }
                
                // 全双工模式：自动继续监听
                if self.isDuplexMode {
                    self.streamingASR?.restartListening()
                }
            }
        }
    }

    /// 停止监听
    func stopListening() {
        if isDuplexMode {
            // 全双工模式：停止流式 ASR
            streamingASR?.stopListening()
            print("[Pipeline] 停止全双工流式识别")
        }
        
        audioEngine.stopCapture()
        print("[Pipeline] 停止录音，正在刷出 VAD 缓存...")
        Task { @MainActor in
            self.appState?.isRecording = false
            self.appState?.statusText = "处理中..."
        }
        
        // 非全双工模式：flush VAD
        if !isDuplexMode {
            vad.flush { [weak self] in
                self?.vad.reset()
                print("[Pipeline] VAD flush 完成并已 reset")
                Task { @MainActor in
                    if self?.appState?.isTalkMode == true {
                        self?.appState?.status = .listening
                    } else if self?.appState?.status == .listening {
                        self?.appState?.status = .idle
                    }
                }
            }
        }
    }

    /// 测试 LLM 连接 — 绕过音频，直接发消息
    @MainActor
    func testLLM() {
        print("[Pipeline] === 测试 LLM 连接 ===")
        let isMuted = self.appState?.ttsMuted ?? false
        processWithLLM(userText: "你好，请用一句话介绍你自己", isMuted: isMuted)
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
                case .silence, .processing:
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
        let config = cachedConfig

        // --- VAD ---
        // 当前使用能量检测，未来可集成 MLX Audio VAD
        print("[Pipeline] VAD: 能量检测模式")

        // --- ASR (异步加载模型) ---
        if config.asrBackend == ASRBackend.mlx.rawValue {
            let modelRepo = config.asrModelRepo
            Task { [weak self] in
                guard let self = self else { return }
                do {
                    try await self.asr.initialize(modelRepo: modelRepo)
                    print("[Pipeline] ASR: MLX Audio 已加载 (\(modelRepo))")
                } catch {
                    print("[Pipeline] ASR MLX Audio 加载失败，回退 Apple Speech: \(error)")
                    self.asr.initializeAppleSpeech(language: config.asrLanguage)
                }
            }
        } else {
            print("[Pipeline] ASR: Apple Speech，语言=\(config.asrLanguage)")
            asr.initializeAppleSpeech(language: config.asrLanguage)
            // 等待授权完成（使用异步 Task，避免并发问题）
            Task {
                try? await Task.sleep(nanoseconds: 500_000_000) // 0.5 秒
                print("[Pipeline] ASR Apple Speech 初始化完成")
            }
        }

        // --- TTS (异步加载模型) ---
        if config.ttsBackend == TTSBackend.mlx.rawValue {
            let modelRepo = config.ttsModelRepo
            Task { [weak self] in
                guard let self = self else { return }
                do {
                    try await self.tts.initialize(modelRepo: modelRepo)
                    print("[Pipeline] TTS: MLX Audio 已加载 (\(modelRepo))")
                } catch {
                    print("[Pipeline] TTS MLX Audio 加载失败：\(error)")
                    // 加载失败时回退到系统 TTS
                    self.tts.initializeSystemTTS(language: "zh-CN", rate: Float(config.ttsSpeed))
                    print("[Pipeline] TTS: 已回退到系统语音合成")
                }
            }
        } else if config.ttsBackend == TTSBackend.system.rawValue {
            tts.initializeSystemTTS(language: "zh-CN", rate: Float(config.ttsSpeed))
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

            // 更新 VAD 全双工模式
            self.vad.setTalkMode(state.isTalkMode)

            print("[Pipeline] LLM 配置: \(config.endpoint) model=\(config.model) format=\(state.llmAPIFormat) talkMode=\(state.isTalkMode)")
        }
    }

    // MARK: - Pipeline 核心流程

    private func handleSpeechSegment(_ samples: [Float]) {
        // 过滤音频段（全双工模式下允许最长30秒，普通模式10秒）
        let durationSeconds = Double(samples.count) / 16000.0
        let isTalkMode = cachedConfig.vadMinSpeechDuration < 0.5  // 简单判断：全双工模式的 minSpeechDuration 通常更小
        let maxDuration = isTalkMode ? 30.0 : 10.0
        guard durationSeconds >= 0.2 && durationSeconds <= maxDuration else {
            if durationSeconds > maxDuration {
                print("[Pipeline] ⚠ 音频段过长 (\(String(format: "%.1f", durationSeconds))秒)，丢弃（超过限制 \(maxDuration)秒）")
            }
            return
        }

        print("[Pipeline] === handleSpeechSegment: \(samples.count) samples (\(String(format: "%.1f", durationSeconds))秒) (isSpeaking=\(isSpeaking)) ===")

        // TTS 播放期间：如果检测到语音，只打断播放，不把播放声音当作用户输入
        if isSpeaking {
            print("[Pipeline] TTS 播放中检测到声音，仅打断播放（忽略回声）")
            interruptCurrentResponse()
            return
        }

        // 1. ASR 识别（异步）
        Task { @MainActor in
            appState?.status = .thinking
            appState?.statusText = "正在识别语音..."
            appState?.currentTranscript = ""
        }

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let isMuted = self.appState?.ttsMuted ?? false
            self.asr.recognizeAsync(samples: samples) { [weak self] text in
                guard let self = self else { return }
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                print("[Pipeline] ASR 原始结果: '\(text)' (cleaned: '\(cleaned)' length=\(cleaned.count))")

                // 过滤无效结果
                let isEmpty = cleaned.isEmpty
                let isFallback = cleaned.hasPrefix("[语音")
                let isTooShort = cleaned.count <= 1 && !isEmpty
                let isOnlySpecialTokens = !isEmpty && cleaned.allSatisfy({ "<|>".contains($0) })

                guard !isEmpty && !isFallback && !isTooShort && !isOnlySpecialTokens else {
                    print("[Pipeline] ⚠ ASR 返回无效结果: empty=\(isEmpty) fallback=\(isFallback) tooShort=\(isTooShort) specialOnly=\(isOnlySpecialTokens) raw='\(cleaned)'")
                    Task { @MainActor in
                        let isTalkMode = self.appState?.isTalkMode ?? false
                        self.appState?.status = isTalkMode ? .listening : .idle
                        self.appState?.statusText = "未检测到有效语音"
                        // 在全双工模式下，不调用 LLM
                        if isTalkMode {
                            print("[Pipeline] 全双工模式：ASR 无效，不调用 LLM，恢复监听")
                        }
                    }
                    return
                }

                Task { @MainActor in
                    self.appState?.currentTranscript = text
                    self.appState?.statusText = "正在思考..."
                    self.appState?.addMessage(ChatMessage(role: .user, content: text))
                }

                // 3. LLM 生成 + TTS 播放
                print("[Pipeline] 开始调用 LLM...")
                Task { @MainActor in
                    self.appState?.statusText = "正在思考..."
                }
                self.processWithLLM(userText: text, isMuted: isMuted)
            }
        }
    }

    private func processWithLLM(userText: String, isMuted: Bool) {
        print("[Pipeline] processWithLLM: '\(userText)'")

        // 每次调用前重新读取 LLM 配置（支持动态修改设置）
        configureLLM()

        // 更新系统提示词
        let prompt = cachedConfig.llmSystemPrompt
        if !prompt.isEmpty {
            conversation.updateSystemPrompt(prompt)
        }

        // 取消之前的任务
        currentLLMTask?.cancel()

        let isMutedCopy = isMuted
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

                    // 跳过空 token
                    let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }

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
                            print("[Pipeline] 句子完成，送 TTS: '\(sentence.prefix(30))'")
                            if isMutedCopy {
                                print("[Pipeline] TTS 静音模式，仅显示文字")
                            } else {
                                await MainActor.run {
                                    self.appState?.status = .speaking
                                    self.appState?.statusText = "正在合成语音..."
                                }
                                self.speakText(sentence, isMuted: false)
                            }
                        }
                    }
                }

                // 处理剩余文本
                if !Task.isCancelled && !sentenceBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if isMutedCopy {
                        print("[Pipeline] TTS 静音模式，跳过剩余文本播放")
                    } else {
                        self.speakText(sentenceBuffer, isMuted: false)
                    }
                }

                self.conversation.addAssistantMessage(fullResponse)
                print("[Pipeline] LLM 完成，共 \(tokenCount) tokens")

            } catch {
                print("[Pipeline] ✗ LLM 错误: \(error)")
                if !Task.isCancelled {
                    let errorText = fullResponse + "\n[错误: \(error.localizedDescription)]"
                    await MainActor.run {
                        self.appState?.updateLastAssistantMessage(errorText)
                        self.appState?.statusText = "错误: \(error.localizedDescription)"
                        self.appState?.status = .idle
                    }
                }
            }

            await MainActor.run {
                if self.appState?.isTalkMode == true {
                    self.appState?.status = .listening
                    self.appState?.statusText = "全双工对话中..."
                    // 恢复 VAD 监听
                    self.vad.resumeListening()
                } else {
                    // 普通模式：也恢复监听，允许连续对话
                    self.appState?.status = .listening
                    self.appState?.statusText = "录音中..."
                    self.vad.resumeListening()
                }
            }
        }
    }

    private func speakText(_ text: String, isMuted: Bool) {
        guard cachedConfig.ttsBackend != TTSBackend.disabled.rawValue else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        print("[Pipeline] speakText: '\(trimmed.prefix(50))' backend=\(cachedConfig.ttsBackend)")

        if isMuted {
            print("[Pipeline] TTS 静音模式，跳过播放: '\(trimmed.prefix(30))'")
            return
        }

        let ttsBackend = cachedConfig.ttsBackend
        let ttsSpeed = Float(cachedConfig.ttsSpeed)
        let ttsVoice = cachedConfig.ttsVoice
        let ttsEngine = self.tts
        let audioEngine = self.audioEngine

        Task { [weak self] in
            guard let self = self else { return }

            // 检查是否需要排队
            if self.isSpeaking {
                print("[Pipeline] TTS 忙，排队句子: '\(trimmed.prefix(30))'")
                self.pendingSentences.append(trimmed)
                return
            }
            self.isSpeaking = true

            // 如果已经排队，直接返回
            if await MainActor.run(body: { [weak self] in
                self?.pendingSentences.contains(trimmed) ?? false
            }) {
                return
            }

            if ttsBackend == TTSBackend.mlx.rawValue,
               let result = await ttsEngine.synthesizeAsync(text: trimmed, speed: ttsSpeed, voice: ttsVoice) {
                await MainActor.run {
                    audioEngine.play(samples: result.samples, sampleRate: result.sampleRate) { [weak self] in
                        Task { @MainActor [weak self] in
                            self?.isSpeaking = false
                            self?.processPendingSentences()
                        }
                    }
                }
            } else {
                    // MLX TTS 不可用，回退系统 TTS
                    print("[Pipeline] MLX TTS 不可用，回退系统语音: '\(trimmed.prefix(30))'")
                    await MainActor.run {
                        ttsEngine.speakWithSystem(text: trimmed)
                    }
                    // 系统 TTS 是异步的，延迟后清理状态
                    try? await Task.sleep(nanoseconds: 500_000_000) // 500ms
                    await MainActor.run { [weak self] in
                        self?.isSpeaking = false
                        self?.processPendingSentences()
                    }
                }
        }
    }

    @MainActor
    private func processPendingSentences() {
        guard !pendingSentences.isEmpty && !isSpeaking else { return }
        let next = pendingSentences.removeFirst()
        let isMuted = self.appState?.ttsMuted ?? false
        print("[Pipeline] 处理排队句子: '\(next.prefix(30))'")
        speakText(next, isMuted: isMuted)
    }

    /// 打断当前 LLM 生成和 TTS 播放
    func interruptPlayback() {
        interruptCurrentResponse()
    }

    /// 打断当前 LLM 生成和 TTS 播放
    private func interruptCurrentResponse() {
        print("[Pipeline] 正在打断当前响应...")
        
        // 取消 LLM 生成
        currentLLMTask?.cancel()
        currentLLMTask = nil
        llm.cancel()
        
        // 清空待处理的句子，但不要立即停止当前正在播放的 TTS
        // 这样可以让当前句子播放完成，避免说话不完整
        pendingSentences.removeAll()
        
        // 更新状态
        isSpeaking = false
        
        // 通知 UI 打断状态
        Task { @MainActor in
            self.appState?.statusText = "已打断，准备新对话..."
            self.appState?.status = .listening
        }
        
        print("[Pipeline] 响应已打断（当前 TTS 播放将完成）")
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