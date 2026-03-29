import Foundation

/// sherpa-onnx C API 的 Swift 封装层
/// 需要通过 Bridging Header 导入 sherpa-onnx C 头文件
/// 实际调用依赖编译好的 libsherpa-onnx.dylib + libonnxruntime.dylib

// MARK: - VAD 封装

final class SherpaOnnxVadWrapper {
    private var vad: OpaquePointer?

    init(modelPath: String, threshold: Float, minSpeechDuration: Float,
         minSilenceDuration: Float, sampleRate: Int) throws {
        #if canImport(SherpaOnnxC)
        var config = SherpaOnnxVadModelConfig()
        config.sileroVad.model = strdup(modelPath)
        config.sileroVad.threshold = threshold
        config.sileroVad.minSpeechDuration = minSpeechDuration
        config.sileroVad.minSilenceDuration = minSilenceDuration
        config.sampleRate = Int32(sampleRate)
        config.numThreads = 2
        config.debug = 0

        vad = SherpaOnnxCreateVoiceActivityDetector(&config, 30)
        guard vad != nil else {
            throw SherpaError.initFailed("VAD 初始化失败")
        }
        #else
        print("[VAD] sherpa-onnx 库未链接，使用回退 VAD")
        throw SherpaError.initFailed("sherpa-onnx 库未链接，将使用能量检测回退")
        #endif
    }

    func acceptWaveform(samples: [Float]) {
        #if canImport(SherpaOnnxC)
        guard let vad = vad else { return }
        samples.withUnsafeBufferPointer { ptr in
            SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, ptr.baseAddress, Int32(samples.count))
        }
        #endif
    }

    func hasSpeechSegment() -> Bool {
        #if canImport(SherpaOnnxC)
        guard let vad = vad else { return false }
        return SherpaOnnxVoiceActivityDetectorDetected(vad) == 1
        #else
        return false
        #endif
    }

    func getSpeechSegment() -> [Float]? {
        #if canImport(SherpaOnnxC)
        guard let vad = vad else { return nil }
        let segment = SherpaOnnxVoiceActivityDetectorFront(vad)
        defer { SherpaOnnxVoiceActivityDetectorPop(vad) }

        guard let samples = segment?.pointee.samples else { return nil }
        let count = Int(segment?.pointee.n ?? 0)
        return Array(UnsafeBufferPointer(start: samples, count: count))
        #else
        return nil
        #endif
    }

    deinit {
        #if canImport(SherpaOnnxC)
        if let vad = vad {
            SherpaOnnxDestroyVoiceActivityDetector(vad)
        }
        #endif
    }
}

// MARK: - ASR 封装

final class SherpaOnnxASRWrapper {
    private var recognizer: OpaquePointer?

    init(modelPath: String, tokensPath: String, sampleRate: Int = 16000) throws {
        #if canImport(SherpaOnnxC)
        var config = SherpaOnnxOfflineRecognizerConfig()
        config.modelConfig.senseVoice.model = strdup(modelPath)
        config.modelConfig.tokens = strdup(tokensPath)
        config.modelConfig.numThreads = 2
        config.modelConfig.debug = 0

        recognizer = SherpaOnnxCreateOfflineRecognizer(&config)
        guard recognizer != nil else {
            throw SherpaError.initFailed("ASR 初始化失败")
        }
        #else
        print("[ASR] sherpa-onnx 库未链接")
        throw SherpaError.initFailed("sherpa-onnx 库未链接")
        #endif
    }

    /// 识别一段音频，返回文本
    func recognize(samples: [Float], sampleRate: Int = 16000) -> String {
        #if canImport(SherpaOnnxC)
        guard let recognizer = recognizer else { return "" }

        let stream = SherpaOnnxCreateOfflineStream(recognizer)
        defer { SherpaOnnxDestroyOfflineStream(stream) }

        samples.withUnsafeBufferPointer { ptr in
            SherpaOnnxAcceptWaveformOffline(stream, Int32(sampleRate), ptr.baseAddress, Int32(samples.count))
        }

        SherpaOnnxDecodeOfflineStream(recognizer, stream)

        let result = SherpaOnnxGetOfflineStreamResult(stream)
        defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }

        if let text = result?.pointee.text {
            return String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
        #else
        return "[ASR 未就绪 - 需要链接 sherpa-onnx]"
        #endif
    }

    deinit {
        #if canImport(SherpaOnnxC)
        if let recognizer = recognizer {
            SherpaOnnxDestroyOfflineRecognizer(recognizer)
        }
        #endif
    }
}

// MARK: - TTS 封装

final class SherpaOnnxTTSWrapper {
    private var tts: OpaquePointer?

    init(modelPath: String, tokensPath: String, dictDir: String? = nil,
         lexicon: String? = nil, sampleRate: Int = 22050) throws {
        #if canImport(SherpaOnnxC)
        var config = SherpaOnnxOfflineTtsConfig()
        config.model.vits.model = strdup(modelPath)
        config.model.vits.tokens = strdup(tokensPath)
        if let dictDir = dictDir {
            config.model.vits.dictDir = strdup(dictDir)
        }
        if let lexicon = lexicon {
            config.model.vits.lexicon = strdup(lexicon)
        }
        config.model.numThreads = 2
        config.model.debug = 0

        tts = SherpaOnnxCreateOfflineTts(&config)
        guard tts != nil else {
            throw SherpaError.initFailed("TTS 初始化失败")
        }
        #else
        print("[TTS] sherpa-onnx 库未链接")
        throw SherpaError.initFailed("sherpa-onnx 库未链接")
        #endif
    }

    /// 合成语音，返回 PCM samples 和采样率
    func synthesize(text: String, speakerId: Int = 0, speed: Float = 1.0) -> (samples: [Float], sampleRate: Int)? {
        #if canImport(SherpaOnnxC)
        guard let tts = tts else { return nil }

        let audio = SherpaOnnxOfflineTtsGenerate(tts, text, Int32(speakerId), speed)
        defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }

        guard let samples = audio?.pointee.samples else { return nil }
        let count = Int(audio?.pointee.n ?? 0)
        let sampleRate = Int(audio?.pointee.sampleRate ?? 22050)

        let result = Array(UnsafeBufferPointer(start: samples, count: count))
        return (result, sampleRate)
        #else
        return nil
        #endif
    }

    deinit {
        #if canImport(SherpaOnnxC)
        if let tts = tts {
            SherpaOnnxDestroyOfflineTts(tts)
        }
        #endif
    }
}

// MARK: - 错误类型

enum SherpaError: Error, LocalizedError {
    case initFailed(String)
    case modelNotFound(String)

    var errorDescription: String? {
        switch self {
        case .initFailed(let msg): return "sherpa-onnx 初始化失败: \(msg)"
        case .modelNotFound(let path): return "模型文件未找到: \(path)"
        }
    }
}
