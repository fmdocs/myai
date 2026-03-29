import Foundation

/// Silero VAD 处理器 — 通过 sherpa-onnx 的 VAD API 实现
/// 检测语音段起止，过滤背景噪音
final class VADProcessor {
    enum State: String {
        case silence = "静音"
        case speech = "说话"
    }

    struct Config {
        var threshold: Float = 0.5
        var minSpeechDurationSeconds: Float = 0.15
        var minSilenceDurationSeconds: Float = 0.4
        var sampleRate: Int = 16000
        var speechEnergyThreshold: Float = 0.0003
    }

    private var config: Config
    private var state: State = .silence
    private var speechBuffer: [Float] = []
    private var speechSampleCount: Int = 0   // 连续语音的样本数
    private var silenceSampleCount: Int = 0   // 连续静音的样本数
    private var vadWrapper: SherpaOnnxVadWrapper?

    /// 原始音频环形缓冲 — 保留最近 N 秒音频，确保 flush 时总有数据
    private var rawRingBuffer: [Float] = []
    private let maxRingBufferSamples: Int  // sampleRate * maxSeconds

    /// 检测到完整语音段的回调
    var onSpeechSegment: (([Float]) -> Void)?
    /// 语音状态变化回调
    var onStateChange: ((State) -> Void)?

    private let queue = DispatchQueue(label: "com.myai.vad", qos: .userInteractive)

    init(config: Config = Config()) {
        self.config = config
        self.maxRingBufferSamples = config.sampleRate * 30  // 保留最多 30 秒
    }

    /// 初始化 sherpa-onnx VAD 模型
    func initialize(modelPath: String) throws {
        vadWrapper = try SherpaOnnxVadWrapper(
            modelPath: modelPath,
            threshold: config.threshold,
            minSpeechDuration: config.minSpeechDurationSeconds,
            minSilenceDuration: config.minSilenceDurationSeconds,
            sampleRate: config.sampleRate
        )
    }

    /// 处理音频 chunk — 线程安全
    func process(samples: [Float]) {
        queue.async { [self] in
            if let vad = vadWrapper {
                processWithSherpaVAD(samples: samples, vad: vad)
            } else {
                processWithEnergyVAD(samples: samples)
            }
        }
    }

    private func processWithSherpaVAD(samples: [Float], vad: SherpaOnnxVadWrapper) {
        vad.acceptWaveform(samples: samples)

        while vad.hasSpeechSegment() {
            if let segment = vad.getSpeechSegment() {
                let oldState = state
                state = .speech
                if oldState != .speech {
                    onStateChange?(.speech)
                }
                onSpeechSegment?(segment)
                state = .silence
                onStateChange?(.silence)
            }
        }
    }

    /// 基于能量的简单 VAD（回退方案）
    private var logCounter = 0
    private func processWithEnergyVAD(samples: [Float]) {
        // 累积到环形缓冲
        rawRingBuffer.append(contentsOf: samples)
        if rawRingBuffer.count > maxRingBufferSamples {
            rawRingBuffer.removeFirst(rawRingBuffer.count - maxRingBufferSamples)
        }

        let energy = samples.reduce(0) { $0 + $1 * $1 } / Float(max(samples.count, 1))
        let isSpeech = energy > config.speechEnergyThreshold

        // 用样本数计算时间
        let minSpeechSamples = Int(config.minSpeechDurationSeconds * Float(config.sampleRate))
        let minSilenceSamples = Int(config.minSilenceDurationSeconds * Float(config.sampleRate))

        // 每30次回调打日志
        logCounter += 1
        if logCounter % 30 == 0 {
            print("[VAD] energy=\(String(format: "%.6f", energy)) speech=\(isSpeech) state=\(state.rawValue) buf=\(speechBuffer.count) speechSamples=\(speechSampleCount) silenceSamples=\(silenceSampleCount)")
        }

        switch state {
        case .silence:
            if isSpeech {
                speechSampleCount += samples.count
                speechBuffer.append(contentsOf: samples)
                if speechSampleCount >= minSpeechSamples {
                    state = .speech
                    silenceSampleCount = 0
                    print("[VAD] → 检测到语音开始")
                    onStateChange?(.speech)
                }
            } else {
                speechSampleCount = 0
                speechBuffer.removeAll()
            }

        case .speech:
            speechBuffer.append(contentsOf: samples)
            if isSpeech {
                silenceSampleCount = 0
            } else {
                silenceSampleCount += samples.count
                if silenceSampleCount >= minSilenceSamples {
                    emitSegment()
                }
            }
        }
    }

    private func emitSegment() {
        let segment = speechBuffer
        let duration = Float(segment.count) / Float(config.sampleRate)
        print("[VAD] ✓ 语音段完成: \(segment.count) samples (\(String(format: "%.1f", duration))秒)")
        speechBuffer.removeAll()
        rawRingBuffer.removeAll()  // 已发出，清空环形缓冲
        speechSampleCount = 0
        silenceSampleCount = 0
        state = .silence
        onStateChange?(.silence)
        if segment.count > config.sampleRate / 5 {
            onSpeechSegment?(segment)
        } else {
            print("[VAD] ⚠ 语音段太短，丢弃")
        }
    }

    /// 刷出当前缓存的语音数据（停止录音时调用）— 线程安全
    func flush(completion: (() -> Void)? = nil) {
        queue.async { [self] in
            if !speechBuffer.isEmpty {
                // 有 VAD 检测到的语音缓冲，直接发
                print("[VAD] flush: 刷出 speechBuffer \(speechBuffer.count) 样本")
                emitSegment()
            } else if !rawRingBuffer.isEmpty {
                // speechBuffer 为空但有原始音频 — 用环形缓冲兜底
                let minSamples = config.sampleRate / 5  // 至少 0.2 秒
                if rawRingBuffer.count >= minSamples {
                    let segment = rawRingBuffer
                    let duration = Float(segment.count) / Float(config.sampleRate)
                    print("[VAD] flush: speechBuffer 为空，使用 rawRingBuffer \(segment.count) 样本 (\(String(format: "%.1f", duration))秒)")
                    rawRingBuffer.removeAll()
                    onSpeechSegment?(segment)
                } else {
                    print("[VAD] flush: rawRingBuffer 太短 (\(rawRingBuffer.count) samples)，丢弃")
                }
            } else {
                print("[VAD] flush: 所有缓冲区为空")
            }
            completion?()
        }
    }

    func reset() {
        queue.async { [self] in
            state = .silence
            speechBuffer.removeAll()
            rawRingBuffer.removeAll()
            speechSampleCount = 0
            silenceSampleCount = 0
        }
    }
}
