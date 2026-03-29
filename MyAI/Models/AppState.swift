import SwiftUI
import Combine

// MARK: - 引擎后端枚举

enum VADBackend: String, CaseIterable, Identifiable {
    case energy = "能量检测"
    case sherpaOnnx = "Sherpa-ONNX (Silero)"
    var id: String { rawValue }
}

enum ASRBackend: String, CaseIterable, Identifiable {
    case appleSpeech = "Apple Speech"
    case sherpaOnnx = "Sherpa-ONNX (SenseVoice)"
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
    case sherpaOnnx = "Sherpa-ONNX (MeloTTS)"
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
    @Published var messages: [ChatMessage] = []
    @Published var currentTranscript: String = ""
    @Published var audioLevel: Float = 0  // 0.0 ~ 1.0 音量级别

    // --- VAD 设置 ---
    @AppStorage("vadBackend") var vadBackend: String = VADBackend.energy.rawValue
    @AppStorage("vadThreshold") var vadThreshold: Double = 0.5
    @AppStorage("vadSpeechThreshold") var vadSpeechThreshold: Double = 0.0003
    @AppStorage("vadMinSpeechDuration") var vadMinSpeechDuration: Double = 0.15
    @AppStorage("vadMinSilenceDuration") var vadMinSilenceDuration: Double = 0.4

    // --- ASR 设置 ---
    @AppStorage("asrBackend") var asrBackend: String = ASRBackend.appleSpeech.rawValue
    @AppStorage("asrLanguage") var asrLanguage: String = "zh-Hans"

    // --- LLM 设置 ---
    @AppStorage("llmAPIFormat") var llmAPIFormat: String = LLMAPIFormat.openAI.rawValue
    @AppStorage("llmEndpoint") var llmEndpoint: String = "http://localhost:8000"
    @AppStorage("llmModel") var llmModel: String = "Qwen3.5-4B"
    @AppStorage("llmAPIKey") var llmAPIKey: String = ""
    @AppStorage("llmTemperature") var llmTemperature: Double = 0.7
    @AppStorage("llmMaxTokens") var llmMaxTokens: Int = 2048
    @AppStorage("llmEnableThinking") var llmEnableThinking: Bool = false
    @AppStorage("llmSystemPrompt") var llmSystemPrompt: String = "你是一个有帮助的中文AI助手，回答简洁明了。"

    // --- TTS 设置 ---
    @AppStorage("ttsBackend") var ttsBackend: String = TTSBackend.system.rawValue
    @AppStorage("ttsSpeakerId") var ttsSpeakerId: Int = 0
    @AppStorage("ttsSpeed") var ttsSpeed: Double = 1.0

    /// 修正旧缓存值（@AppStorage 会保留旧值）
    func migrateSettingsIfNeeded() {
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
    }

    func updateLastAssistantMessage(_ text: String) {
        if let index = messages.lastIndex(where: { $0.role == .assistant }) {
            messages[index].content = text
        }
    }
}
