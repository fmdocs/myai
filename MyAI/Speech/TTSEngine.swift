import Foundation
import AVFoundation

/// TTS 引擎 — sherpa-onnx MeloTTS / 系统语音合成
final class TTSEngine {
    private var wrapper: SherpaOnnxTTSWrapper?
    private var useSystemTTS = false
    private let systemSynthesizer = AVSpeechSynthesizer()
    private var systemVoiceLanguage = "zh-CN"
    private var systemRate: Float = 0.5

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
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: systemVoiceLanguage)
        utterance.rate = systemRate
        systemSynthesizer.speak(utterance)
    }

    func stopSystemTTS() {
        systemSynthesizer.stopSpeaking(at: .immediate)
    }

    func initialize(modelsDir: String) throws {
        let modelPath = (modelsDir as NSString).appendingPathComponent("tts/model.onnx")
        let tokensPath = (modelsDir as NSString).appendingPathComponent("tts/tokens.txt")
        let dictDir = (modelsDir as NSString).appendingPathComponent("tts/dict")
        let lexicon = (modelsDir as NSString).appendingPathComponent("tts/lexicon.txt")

        let fm = FileManager.default
        guard fm.fileExists(atPath: modelPath) else {
            throw SherpaError.modelNotFound(modelPath)
        }

        wrapper = try SherpaOnnxTTSWrapper(
            modelPath: modelPath,
            tokensPath: tokensPath,
            dictDir: fm.fileExists(atPath: dictDir) ? dictDir : nil,
            lexicon: fm.fileExists(atPath: lexicon) ? lexicon : nil
        )
    }

    /// 合成语音（仅 sherpa-onnx 后端有效，系统 TTS 使用 speakWithSystem）
    func synthesize(text: String, speakerId: Int = 0, speed: Float = 1.0) -> (samples: [Float], sampleRate: Int)? {
        guard let wrapper = wrapper else {
            return nil
        }
        return wrapper.synthesize(text: text, speakerId: speakerId, speed: speed)
    }

    /// 将文本按句子拆分，逐句合成
    func synthesizeStreaming(text: String, speakerId: Int = 0,
                            onChunk: @escaping ([Float], Int) -> Void) {
        let sentences = splitIntoSentences(text)
        for sentence in sentences {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let result = synthesize(text: trimmed, speakerId: speakerId) {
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

    /// 占位实现
    private func simulateTTS(text: String) -> (samples: [Float], sampleRate: Int)? {
        // 生成静音（开发阶段）
        let sampleRate = 22050
        let duration = 0.5
        let samples = [Float](repeating: 0, count: Int(Double(sampleRate) * duration))
        return (samples, sampleRate)
    }
}
