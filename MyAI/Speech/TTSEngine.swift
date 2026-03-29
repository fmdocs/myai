import Foundation
import AVFoundation

/// TTS 引擎 — MLX Audio (Soprano/Kokoro 等) / 系统语音合成
final class TTSEngine {
    private var wrapper: MLXAudioTTSWrapper?
    private var useSystemTTS = false
    private let systemSynthesizer = AVSpeechSynthesizer()
    private var systemVoiceLanguage = "zh-CN"
    private var systemRate: Float = 0.5
    
    /// TTS 缓存 - 避免重复合成相同文本
    private var ttsCache: [String: (samples: [Float], sampleRate: Int)] = [:]
    private let maxCacheSize = 50  // 最多缓存 50 句

    init() {}

    /// 初始化系统 TTS (AVSpeechSynthesizer)
    func initializeSystemTTS(language: String = "zh-CN", rate: Float = 0.5) {
        useSystemTTS = true
        systemVoiceLanguage = language
        systemRate = rate
        print("[TTS] 系统语音合成已就绪 (\(language))")
    }

    /// 使用系统 TTS 朗读（不返回 PCM，直接播放）
    func speakWithSystem(text: String) {
        guard useSystemTTS else { return }
        
        // 确保在主线程上执行，避免线程优先级问题
        if Thread.isMainThread {
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: systemVoiceLanguage)
            utterance.rate = systemRate
            systemSynthesizer.speak(utterance)
        } else {
            DispatchQueue.main.async {
                let utterance = AVSpeechUtterance(string: text)
                utterance.voice = AVSpeechSynthesisVoice(language: self.systemVoiceLanguage)
                utterance.rate = self.systemRate
                self.systemSynthesizer.speak(utterance)
            }
        }
    }

    func stopSystemTTS() {
        systemSynthesizer.stopSpeaking(at: .immediate)
    }

    /// 初始化 MLX Audio TTS 模型（异步）
    func initialize(modelRepo: String) async throws {
        print("[TTS] 初始化 MLX Audio，模型仓库: \(modelRepo)")
        let ttsWrapper = MLXAudioTTSWrapper()
        try await ttsWrapper.initialize(modelRepo: modelRepo)
        self.wrapper = ttsWrapper
        print("[TTS] MLX Audio TTS 已加载")
    }

    /// 合成语音（仅 MLX Audio 后端有效，系统 TTS 使用 speakWithSystem）
    /// 注意：MLX Audio 的 generate 是异步的，此方法在后台线程执行
    func synthesize(text: String, speed: Float = 1.0) -> (samples: [Float], sampleRate: Int)? {
        // MLX Audio TTS 是异步的，此处不适用同步接口
        // 请使用 synthesizeAsync
        return nil
    }

    /// 异步合成语音
    func synthesizeAsync(text: String, speed: Float = 1.0, voice: String? = nil) async -> (samples: [Float], sampleRate: Int)? {
        // 检查缓存
        let cacheKey = "\(text)_speed\(speed)_voice\(voice ?? "nil")"
        if let cached = ttsCache[cacheKey] {
            print("[TTS] 缓存命中：'\(text.prefix(20))...'")
            return cached
        }
        
        guard let wrapper = wrapper else { return nil }
        let result = await wrapper.synthesize(text: text, speed: speed, voice: voice)
        
        // 缓存结果
        if let result = result {
            ttsCache[cacheKey] = result
            
            // 限制缓存大小
            if ttsCache.count > maxCacheSize {
                // 移除最早的缓存
                if let firstKey = ttsCache.keys.first {
                    ttsCache.removeValue(forKey: firstKey)
                }
            }
            print("[TTS] 缓存已保存，当前缓存数：\(ttsCache.count)")
        }
        
        return result
    }
    
    /// 清空 TTS 缓存
    func clearCache() {
        ttsCache.removeAll()
        print("[TTS] 缓存已清空")
    }

    /// 将文本按句子拆分，逐句合成
    func synthesizeStreaming(text: String, speed: Float = 1.0,
                            onChunk: @escaping ([Float], Int) -> Void) {
        let sentences = splitIntoSentences(text)
        for sentence in sentences {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let result = synthesize(text: trimmed, speed: speed) {
                onChunk(result.samples, result.sampleRate)
            }
        }
    }

    /// 中文断句：按句号、问号、感叹号、换行分割
    private func splitIntoSentences(_ text: String) -> [String] {
        let pattern = "[。？！\\?\\!\\n]+"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return [text]
        }
        let nsText = text as NSString
        var sentences: [String] = []
        var lastEnd = 0

        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches {
            let end = match.range.location + match.range.length
            let range = NSRange(location: lastEnd, length: end - lastEnd)
            let sentence = nsText.substring(with: range)
            if !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sentences.append(sentence)
            }
            lastEnd = end
        }

        // 剩余部分
        if lastEnd < nsText.length {
            let remaining = nsText.substring(from: lastEnd)
            if !remaining.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sentences.append(remaining)
            }
        }

        return sentences.isEmpty ? [text] : sentences
    }
}
