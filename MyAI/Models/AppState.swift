import SwiftUI
import Combine

// MARK: - 引擎后端枚举

enum VADBackend: String, CaseIterable, Identifiable {
    case energy = "能量检测"
    case mlx = "MLX Audio (SmartTurn)"
    var id: String { rawValue }
}

enum ASRBackend: String, CaseIterable, Identifiable {
    case appleSpeech = "Apple Speech"
    case mlx = "MLX Audio (Qwen3-ASR)"
    var id: String { rawValue }
}

enum LLMAPIFormat: String, CaseIterable, Identifiable {
    case openAI = "OpenAI 兼容"
    case ollama = "Ollama"
    var id: String { rawValue }
}

enum TTSBackend: String, CaseIterable, Identifiable {
    case disabled = "关闭"
    case system = "系统语音 (AVSpeech)"
    case mlx = "MLX Audio (Qwen3-TTS)"
    var id: String { rawValue }
}

/// 全局应用状态
@MainActor
final class AppState: ObservableObject {
    enum AssistantStatus: String {
        case idle = "待命"
        case listening = "录音中"
        case thinking = "思考中"
        case speaking = "播放中"
    }

    @Published var status: AssistantStatus = .idle
    @Published var statusText: String = "初始化中..."
    @Published var isRecording: Bool = false
    @Published var isTalkMode: Bool = false  // 全双工模式：麦克风始终开启，自动响应
    @Published var messages: [ChatMessage] = []
    @Published var currentTranscript: String = ""
    @Published var audioLevel: Float = 0  // 0.0 ~ 1.0 音量级别
    @Published var isLoadingMessages: Bool = false  // 加载历史消息的状态
    private var isLoadingMessagesInProgress: Bool = false  // 防止重复加载

    // --- VAD 设置 ---
    @AppStorage("vadBackend") var vadBackend: String = VADBackend.energy.rawValue
    @AppStorage("vadThreshold") var vadThreshold: Double = 0.3  // 降低灵敏度，更容易检测到语音
    @AppStorage("vadSpeechThreshold") var vadSpeechThreshold: Double = 0.0003
    @AppStorage("vadMinSpeechDuration") var vadMinSpeechDuration: Double = 0.1  // 降低最小语音时长，更快响应
    @AppStorage("vadMinSilenceDuration") var vadMinSilenceDuration: Double = 0.3  // 降低静音时长，更快判断结束

    // --- ASR 设置 ---
    @AppStorage("asrBackend") var asrBackend: String = ASRBackend.appleSpeech.rawValue
    @AppStorage("asrModelRepo") var asrModelRepo: String = "/Users/mac/.cache/models/Qwen3-ASR-1.7B-8bit"
    @AppStorage("asrLanguage") var asrLanguage: String = "zh-Hans"

    // --- LLM 设置 ---
    @AppStorage("llmAPIFormat") var llmAPIFormat: String = LLMAPIFormat.openAI.rawValue
    @AppStorage("llmEndpoint") var llmEndpoint: String = "http://localhost:8000"
    @AppStorage("llmModel") var llmModel: String = "Qwen3.5-4B"
    @AppStorage("llmAPIKey") var llmAPIKey: String = ""
    @AppStorage("llmTemperature") var llmTemperature: Double = 0.7
    @AppStorage("llmMaxTokens") var llmMaxTokens: Int = 2048
    @AppStorage("llmEnableThinking") var llmEnableThinking: Bool = false
    @AppStorage("llmSystemPrompt") var llmSystemPrompt: String = "你是一个有帮助的中文 AI 助手，回答简洁明了。"

    // --- TTS 设置 ---
    @AppStorage("ttsBackend") var ttsBackend: String = TTSBackend.system.rawValue
    @AppStorage("ttsModelRepo") var ttsModelRepo: String = "mlx-community/Qwen3-TTS-12Hz-0.6B-Base-8bit"
    @AppStorage("ttsSpeakerId") var ttsSpeakerId: Int = 0
    @AppStorage("ttsSpeed") var ttsSpeed: Double = 0.7  // 降低 30%，正常偏慢语速
    @AppStorage("ttsVoice") var ttsVoice: String = "温柔的年轻中国女性，说话清晰自然"
    @AppStorage("ttsMuted") var ttsMuted: Bool = false  // 静音模式，不播放语音

    /// 音色预设列表
    static let voicePresets: [(name: String, instruct: String)] = [
        ("温柔女声", "温柔的年轻中国女性，说话清晰自然"),
        ("知性女声", "成熟知性的中国女性，语调优雅自信"),
        ("活力男声", "充满活力的年轻中国男性，声音明亮有感染力"),
        ("磁性男声", "低沉稳重的中国男性，声音浑厚有磁性"),
        ("可爱童声", "天真可爱的小女孩声音，说话活泼有趣"),
    ]

    /// 修正旧缓存值
    func migrateSettingsIfNeeded() {
        // sherpaOnnx → mlx
        if vadBackend == "Sherpa-ONNX (Silero)" {
            vadBackend = VADBackend.energy.rawValue
        }
        if asrBackend == "Sherpa-ONNX (SenseVoice)" {
            asrBackend = ASRBackend.mlx.rawValue
        }
        if ttsBackend == "Sherpa-ONNX (MeloTTS)" {
            ttsBackend = TTSBackend.system.rawValue
        }

        if llmEndpoint == "http://localhost:11434" {
            llmEndpoint = "http://localhost:8000"
            print("[AppState] 已迁移 endpoint → http://localhost:8000")
        }
        if llmModel == "qwen3.5-4b" {
            llmModel = "Qwen3.5-4B"
            print("[AppState] 已迁移 model → Qwen3.5-4B")
        }
    }

    var statusIcon: String {
        switch status {
        case .idle: return "mic.circle"
        case .listening: return "mic.circle.fill"
        case .thinking: return "brain"
        case .speaking: return "speaker.wave.2.circle.fill"
        }
    }

    func addMessage(_ message: ChatMessage) {
        messages.append(message)
        saveMessages()
    }

    func updateLastAssistantMessage(_ text: String) {
        if let index = messages.lastIndex(where: { $0.role == .assistant }) {
            messages[index].content = text
            saveMessages()
        }
    }

    // MARK: - 对话历史持久化
    
    @MainActor
    private var messagesFilePath: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appDir = appSupport.appendingPathComponent("MyAI")
        try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
        return appDir.appendingPathComponent("messages.json")
    }
    
    func loadMessages() {
        guard !isLoadingMessagesInProgress else {
            print("[AppState] 消息正在加载中，跳过重复调用")
            return
        }
        isLoadingMessagesInProgress = true
        isLoadingMessages = true

        let filePath = messagesFilePath

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            do {
                let data = try Data(contentsOf: filePath)
                let decoder = JSONDecoder()
                let loadedMessages = try decoder.decode([ChatMessage].self, from: data)

                let messagesToLoad = min(loadedMessages.count, 100)
                let recentMessages = Array(loadedMessages.suffix(messagesToLoad))

                DispatchQueue.main.async {
                    self.messages = recentMessages
                    self.isLoadingMessages = false
                    self.isLoadingMessagesInProgress = false
                    print("[AppState] 已加载 \(recentMessages.count) 条对话记录（共 \(loadedMessages.count) 条）")
                }
            } catch {
                print("[AppState] 加载对话记录失败：\(error)")
                DispatchQueue.main.async {
                    self.messages = []
                    self.isLoadingMessages = false
                    self.isLoadingMessagesInProgress = false
                }
            }
        }
    }
    
    func saveMessages() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(messages)
            try data.write(to: messagesFilePath)
            print("[AppState] 已保存 \(messages.count) 条对话记录")
        } catch {
            print("[AppState] 保存对话记录失败: \(error)")
        }
    }
    
    func clearMessages() {
        messages = []
        saveMessages()
    }

    func exportMessages() -> URL? {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var markdown = "# 对话记录导出\n\n"
        markdown += "导出时间: \(dateFormatter.string(from: Date()))\n\n"
        markdown += "---\n\n"

        for message in messages {
            let roleName = message.role == .user ? "用户" : "助手"
            let timeStr = dateFormatter.string(from: message.timestamp)
            markdown += "### [\(timeStr)] \(roleName)\n\n"
            markdown += "\(message.content)\n\n"
            markdown += "---\n\n"
        }

        let tempDir = FileManager.default.temporaryDirectory
        let fileName = "MyAI_对话记录_\(DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short).replacingOccurrences(of: "/", with: "-")).md"
        let fileURL = tempDir.appendingPathComponent(fileName)

        do {
            try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
            print("[AppState] 对话记录已导出到: \(fileURL.path)")
            return fileURL
        } catch {
            print("[AppState] 导出对话记录失败: \(error)")
            return nil
        }
    }
}