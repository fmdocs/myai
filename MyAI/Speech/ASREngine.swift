import Foundation
import Speech
import AVFoundation

/// ASR 引擎 — sherpa-onnx SenseVoice 或 Apple Speech 回退
final class ASREngine {
    private var wrapper: SherpaOnnxASRWrapper?
    private let sampleRate: Int = 16000

    /// Apple Speech 识别器（回退方案）
    private var speechRecognizer: SFSpeechRecognizer?
    private var useAppleSpeech = false
    private var speechAuthorized = false

    init() {}

    func initialize(modelsDir: String) throws {
        // 优先使用 int8 量化模型，回退到 float 模型
        let fm = FileManager.default
        let int8Path = (modelsDir as NSString).appendingPathComponent("asr/model.int8.onnx")
        let floatPath = (modelsDir as NSString).appendingPathComponent("asr/model.onnx")
        let tokensPath = (modelsDir as NSString).appendingPathComponent("asr/tokens.txt")

        let modelPath: String
        if fm.fileExists(atPath: int8Path) {
            modelPath = int8Path
            print("[ASR] 使用 int8 模型: \(int8Path)")
        } else if fm.fileExists(atPath: floatPath) {
            let attrs = try? fm.attributesOfItem(atPath: floatPath)
            let size = attrs?[.size] as? Int ?? 0
            if size > 100_000 {
                modelPath = floatPath
                print("[ASR] 使用 float 模型: \(floatPath)")
            } else {
                throw SherpaError.modelNotFound("model.onnx 是别名文件，请放置 model.int8.onnx")
            }
        } else {
            throw SherpaError.modelNotFound(int8Path)
        }

        guard fm.fileExists(atPath: tokensPath) else {
            throw SherpaError.modelNotFound(tokensPath)
        }

        wrapper = try SherpaOnnxASRWrapper(
            modelPath: modelPath,
            tokensPath: tokensPath,
            sampleRate: sampleRate
        )
    }

    /// 初始化 Apple Speech 作为回退
    func initializeAppleSpeech(language: String = "zh-Hans") {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language))
        if let sr = speechRecognizer, sr.isAvailable {
            useAppleSpeech = true
            print("[ASR] Apple Speech 已就绪 (中文)")
        } else {
            print("[ASR] Apple Speech 不可用")
        }

        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            self?.speechAuthorized = (status == .authorized)
            print("[ASR] Apple Speech 授权: \(status.rawValue)")
        }
    }

    /// 同步识别（仅 sherpa-onnx）
    func recognize(samples: [Float]) -> String {
        if let wrapper = wrapper {
            return wrapper.recognize(samples: samples, sampleRate: sampleRate)
        }
        let duration = Float(samples.count) / Float(sampleRate)
        return "[语音 \(String(format: "%.1f", duration))秒]"
    }

    /// 异步识别（支持 Apple Speech 回退）
    func recognizeAsync(samples: [Float], completion: @escaping (String) -> Void) {
        // 优先 sherpa-onnx
        if let wrapper = wrapper {
            completion(wrapper.recognize(samples: samples, sampleRate: sampleRate))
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
