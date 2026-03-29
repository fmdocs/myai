import Foundation
import Speech
import AVFoundation

/// ASR 引擎 — MLX Audio (GLMASR) 或 Apple Speech 回退
final class ASREngine {
    private var wrapper: MLXAudioASRWrapper?
    private let sampleRate: Int = 16000
    private var isInitialized = false

    /// Apple Speech 识别器（回退方案）
    private var speechRecognizer: SFSpeechRecognizer?
    private var useAppleSpeech = false
    private var speechAuthorized = false

    init() {}

    /// 初始化 MLX Audio ASR 模型（异步，因为需要加载模型）
    func initialize(modelRepo: String) async throws {
        print("[ASR] 初始化 MLX Audio，模型仓库: \(modelRepo)")
        let asrWrapper = MLXAudioASRWrapper()
        try await asrWrapper.initialize(modelRepo: modelRepo)
        self.wrapper = asrWrapper
        self.isInitialized = true
        print("[ASR] MLX Audio 已加载")
    }

    /// 初始化 Apple Speech 作为回退
    func initializeAppleSpeech(language: String = "zh-Hans") {
        // 创建识别器
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language))
        if let sr = speechRecognizer, sr.isAvailable {
            useAppleSpeech = true
            print("[ASR] Apple Speech 已就绪 (\(language))")
        } else {
            print("[ASR] Apple Speech 不可用")
        }

        // 请求授权（只请求一次，避免重复 XPC 通信）
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                self?.speechAuthorized = (status == .authorized)
                print("[ASR] Apple Speech 授权：\(status.rawValue)")
            }
        }
    }

    /// 模型是否已就绪
    var isReady: Bool {
        return isInitialized
    }

    /// 同步识别（仅 MLX Audio）
    func recognize(samples: [Float]) -> String {
        if let wrapper = wrapper {
            return wrapper.recognize(samples: samples, sampleRate: sampleRate)
        }
        let duration = Float(samples.count) / Float(sampleRate)
        return "[语音 \(String(format: "%.1f", duration))秒]"
    }

    /// 异步识别（支持 Apple Speech 回退）
    func recognizeAsync(samples: [Float], completion: @escaping (String) -> Void) {
        // 优先 MLX Audio
        if let wrapper = wrapper {
            DispatchQueue.global(qos: .userInitiated).async {
                let text = wrapper.recognize(samples: samples, sampleRate: self.sampleRate)
                completion(text)
            }
            return
        }

        // Apple Speech
        if useAppleSpeech && speechAuthorized {
            recognizeWithAppleSpeech(samples: samples, completion: completion)
            return
        }

        let duration = Float(samples.count) / Float(sampleRate)
        completion("[语音 \(String(format: "%.1f", duration))秒]")
    }

    /// 使用 Apple Speech 异步识别
    private func recognizeWithAppleSpeech(samples: [Float], completion: @escaping (String) -> Void) {
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            print("[ASR] Apple Speech 不可用")
            let duration = Float(samples.count) / Float(sampleRate)
            completion("[语音 \(String(format: "%.1f", duration))秒]")
            return
        }

        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(sampleRate),
            channels: 1,
            interleaved: false
        ) else {
            completion("")
            return
        }

        let frameCount = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            completion("")
            return
        }
        buffer.frameLength = frameCount
        if let channelData = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { src in
                channelData.initialize(from: src.baseAddress!, count: samples.count)
            }
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = false
        request.append(buffer)
        request.endAudio()

        let duration = Float(samples.count) / Float(sampleRate)
        print("[ASR] Apple Speech 开始识别 (\(String(format: "%.1f", duration))秒)...")

        var completed = false
        recognizer.recognitionTask(with: request) { result, error in
            guard !completed else { return }
            if let result = result, result.isFinal {
                completed = true
                let text = result.bestTranscription.formattedString
                print("[ASR] Apple Speech 结果: '\(text)'")
                completion(text.isEmpty ? "[语音 \(String(format: "%.1f", duration))秒]" : text)
            } else if let error = error {
                completed = true
                print("[ASR] Apple Speech 错误: \(error.localizedDescription)")
                completion("[语音 \(String(format: "%.1f", duration))秒]")
            }
        }

        // 超时保护
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
            guard !completed else { return }
            completed = true
            print("[ASR] Apple Speech 超时")
            completion("[语音 \(String(format: "%.1f", duration))秒]")
        }
    }
}
