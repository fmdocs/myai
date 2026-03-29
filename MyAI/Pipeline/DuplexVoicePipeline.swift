import Foundation

/// 全双工流式语音管道 - 真正的实时对话系统
/// 特点：
/// 1. 持续监听 - 不间断地监听麦克风
/// 2. 实时识别 - 实时返回识别结果
/// 3. 流式生成 - LLM 流式输出
/// 4. 实时播报 - TTS 边生成边播放
/// 5. 打断支持 - 用户可以随时打断
/// 6. 自恢复 - 打断后自动继续监听
final class DuplexVoicePipeline: ObservableObject {
    private let audioEngine: AudioEngine
    private let streamingASR: StreamingASREngine
    private let tts: TTSEngine
    private let llm: LLMClient
    private let conversation: ConversationManager
    
    @Published var isListening = false
    @Published var isSpeaking = false
    @Published var isThinking = false
    @Published var currentTranscript = ""  // 当前识别中的文本
    @Published var currentResponse = ""    // 当前 LLM 回复
    @Published var audioLevel: Float = 0
    
    private var currentLLMTask: Task<Void, Never>?
    private var isProcessing = false
    private var userSpeechBuffer = ""
    private var lastUserSpeechTime = Date()
    
    init(
        audioEngine: AudioEngine,
        tts: TTSEngine,
        llm: LLMClient,
        conversation: ConversationManager
    ) {
        self.audioEngine = audioEngine
        self.streamingASR = StreamingASREngine()
        self.tts = tts
        self.llm = llm
        self.conversation = conversation
        
        setupCallbacks()
    }
    
    private func setupCallbacks() {
        // 音频级别回调
        audioEngine.onAudioLevel = { [weak self] level in
            DispatchQueue.main.async {
                self?.audioLevel = level
            }
        }
        
        // 音频数据直接传给流式 ASR
        audioEngine.onAudioBuffer = { [weak self] samples in
            self?.streamingASR.appendAudioBuffer(samples)
        }
        
        // 流式 ASR 结果回调
        streamingASR.onResult = { [weak self] text, isFinal in
            DispatchQueue.main.async {
                self?.handleASRResult(text: text, isFinal: isFinal)
            }
        }
        
        // ASR 错误回调
        streamingASR.onError = { [weak self] error in
            print("[DuplexPipeline] ASR 错误: \(error.localizedDescription)")
            DispatchQueue.main.async {
                self?.restartListening()
            }
        }
        
        // ASR 开始回调
        streamingASR.onStart = { [weak self] in
            print("[DuplexPipeline] ASR 开始监听")
            DispatchQueue.main.async {
                self?.isListening = true
            }
        }
        
        // ASR 结束回调
        streamingASR.onEnd = { [weak self] in
            print("[DuplexPipeline] ASR 结束监听")
            DispatchQueue.main.async {
                self?.isListening = false
            }
        }
    }
    
    /// 处理 ASR 识别结果
    private func handleASRResult(text: String, isFinal: Bool) {
        guard !text.isEmpty else { return }
        
        currentTranscript = text
        lastUserSpeechTime = Date()
        
        // 如果用户说话了，打断当前 AI 说话
        if isSpeaking && !isProcessing {
            print("[DuplexPipeline] 检测到用户说话，打断 AI")
            interruptCurrentResponse()
        }
        
        // 如果是最终结果（用户说完一句话）
        if isFinal && !text.isEmpty {
            print("[DuplexPipeline] 用户说完: '\(text)'")
            userSpeechBuffer = text
            processUserSpeech(text)
        }
    }
    
    /// 处理用户语音
    private func processUserSpeech(_ text: String) {
        guard !isProcessing && !text.isEmpty else { return }
        
        isProcessing = true
        isThinking = true
        
        print("[DuplexPipeline] 开始处理: '\(text)'")
        
        // 清空识别缓冲区
        currentTranscript = ""
        
        // 添加用户消息
        let messages = conversation.addUserMessage(text)
        print("[Pipeline] 发送 \(messages.count) 条消息给 LLM")
        
        // 开始 LLM 流式生成
        currentLLMTask = Task { [weak self] in
            guard let self = self else { return }
            
            await MainActor.run {
                self.currentResponse = ""
                self.isThinking = true
            }
            
            do {
                var fullResponse = ""
                
                let stream = self.llm.chatStream(messages: messages)
                
                for try await token in stream {
                    if Task.isCancelled { break }
                    
                    fullResponse += token
                    
                    await MainActor.run {
                        self.currentResponse = fullResponse
                    }
                    
                    // 实时说话
                    let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        await self.speakText(trimmed)
                    }
                }
                
                // LLM 生成完成
                if !Task.isCancelled {
                    await MainActor.run {
                        self.conversation.addAssistantMessage(fullResponse)
                        self.isThinking = false
                        self.isProcessing = false
                        self.currentResponse = ""
                    }
                    
                    print("[DuplexPipeline] LLM 回复完成")
                    
                    // 完成后继续监听
                    restartListening()
                }
                
            } catch {
                print("[DuplexPipeline] LLM 错误: \(error)")
                await MainActor.run {
                    self.isThinking = false
                    self.isProcessing = false
                }
                restartListening()
            }
        }
    }
    
    /// 说话（TTS 播放）
    private func speakText(_ text: String) async {
        await MainActor.run {
            self.isSpeaking = true
        }
        
        // 使用系统 TTS 播放
        tts.speakWithSystem(text: text)
        
        // 等待 TTS 播放完成（简化处理）
        try? await Task.sleep(nanoseconds: UInt64(text.count) * 50_000_000)  // 估算每个字符 50ms
        
        await MainActor.run {
            self.isSpeaking = false
        }
    }
    
    /// 打断当前响应
    func interruptCurrentResponse() {
        print("[DuplexPipeline] 打断响应")
        
        // 取消 LLM 生成
        currentLLMTask?.cancel()
        currentLLMTask = nil
        llm.cancel()
        
        // 停止 TTS
        tts.stopSystemTTS()
        
        // 清空状态
        currentResponse = ""
        isThinking = false
        isSpeaking = false
        isProcessing = false
        
        print("[DuplexPipeline] 已打断，准备新对话")
    }
    
    /// 开始全双工对话
    func startDuplexConversation() {
        print("[DuplexPipeline] 开始全双工对话")
        
        do {
            // 启动音频采集（持续监听）
            try audioEngine.startCapture()
            
            // 开始流式 ASR
            streamingASR.startListening()
            
            DispatchQueue.main.async {
                self.isListening = true
            }
            
            print("[DuplexPipeline] 全双工模式已启动，持续监听中...")
            
        } catch {
            print("[DuplexPipeline] 启动失败: \(error)")
        }
    }
    
    /// 停止全双工对话
    func stopDuplexConversation() {
        print("[DuplexPipeline] 停止全双工对话")
        
        // 停止 ASR
        streamingASR.stopListening()
        
        // 停止音频采集
        audioEngine.stopCapture()
        
        // 打断当前响应
        interruptCurrentResponse()
        
        DispatchQueue.main.async {
            self.isListening = false
            self.currentTranscript = ""
        }
        
        print("[DuplexPipeline] 全双工模式已停止")
    }
    
    /// 重启监听（打断后恢复）
    private func restartListening() {
        guard !isListening else { return }
        
        print("[DuplexPipeline] 恢复监听...")
        
        // 短暂延迟后重启
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.streamingASR.startListening()
        }
    }
}
