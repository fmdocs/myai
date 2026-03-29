import Foundation

/// VAD 处理器 — 基于能量的语音活动检测
/// 支持全双工模式：持续监听，自动分段
final class VADProcessor {
    enum State: String {
        case silence = "静音"
        case speech = "说话"
        case processing = "处理中"  // 正在处理上一轮对话
    }

    struct Config {
        var threshold: Float = 0.5
        var minSpeechDurationSeconds: Float = 0.25  // 增加最小语音时长
        var minSilenceDurationSeconds: Float = 0.6  // 增加最小静音时长
        var sampleRate: Int = 16000
        var speechEnergyThreshold: Float = 0.0006  // 提高能量阈值，减少误触发
        var autoTriggerSilenceSeconds: Float = 3.0  // 增加全双工模式的静音触发时间
    }

    private var config: Config
    private var state: State = .silence
    private var speechBuffer: [Float] = []
    private var speechSampleCount: Int = 0   // 连续语音的样本数
    private var silenceSampleCount: Int = 0   // 连续静音的样本数

    /// 原始音频环形缓冲 — 保留最近 N 秒音频
    private var rawRingBuffer: [Float] = []
    private let maxRingBufferSamples: Int  // sampleRate * maxSeconds

    /// 全双工模式：麦克风持续开启，自动分段触发
    private var isTalkMode = false
    private var autoTriggerTimer: DispatchSourceTimer?
    private var lastTriggerTime: Date = Date()

    /// 检测到完整语音段的回调
    var onSpeechSegment: (([Float]) -> Void)?
    /// 语音状态变化回调
    var onStateChange: ((State) -> Void)?

    private let queue = DispatchQueue(label: "com.myai.vad", qos: .userInteractive)

    init(config: Config = Config()) {
        self.config = config
        self.maxRingBufferSamples = config.sampleRate * 3  // 保留最多 3 秒，减少内存占用（从 10 秒优化）
    }

    /// 设置全双工模式
    func setTalkMode(_ enabled: Bool) {
        queue.async { [self] in
            self.isTalkMode = enabled
            if enabled {
                print("[VAD] 全双工模式已启用，静音超时=\(config.autoTriggerSilenceSeconds)秒")
                startAutoTriggerTimer()
            } else {
                print("[VAD] 全双工模式已关闭")
                stopAutoTriggerTimer()
            }
        }
    }

    private func startAutoTriggerTimer() {
        stopAutoTriggerTimer()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)  // 每 0.5 秒检查一次
        timer.setEventHandler { [weak self] in
            self?.checkAutoTrigger()
        }
        timer.resume()
        autoTriggerTimer = timer
    }

    private func stopAutoTriggerTimer() {
        autoTriggerTimer?.cancel()
        autoTriggerTimer = nil
    }

    private func checkAutoTrigger() {
        guard isTalkMode, state != .processing else { return }

        let now = Date()
        let timeSinceLastTrigger = now.timeIntervalSince(lastTriggerTime)
        let minSilenceSeconds = Double(config.autoTriggerSilenceSeconds)
        let bufferDuration = Double(speechBuffer.count) / Double(config.sampleRate)

        // 每 100 次检查打印一次日志（避免日志过多）
        if Int(now.timeIntervalSince1970 * 2) % 100 == 0 {
            print("[VAD] 🔍 检查触发: 静音\(String(format: "%.1f", timeSinceLastTrigger))秒, 语音缓冲\(String(format: "%.1f", bufferDuration))秒, state=\(state.rawValue)")
        }

        // 检查是否满足自动触发条件：静音超时且有语音数据
        if timeSinceLastTrigger >= minSilenceSeconds && !speechBuffer.isEmpty {
            print("[VAD] ⏰ 自动触发 (静音\(String(format: "%.1f", timeSinceLastTrigger))秒, 语音段\(String(format: "%.1f", bufferDuration))秒)")
            emitSegment(autoTriggered: true)
        }
    }

    /// 处理音频 chunk — 线程安全
    func process(samples: [Float]) {
        queue.async { [self] in
            processWithEnergyVAD(samples: samples)
        }
    }

    /// 基于能量的 VAD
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

        // 每 200 次回调打日志，减少日志输出频率
        logCounter += 1
        if logCounter % 200 == 0 {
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
                    // 重置自动触发计时器，从语音开始时间重新计算
                    lastTriggerTime = Date()
                    print("[VAD] → 检测到语音开始，重置触发计时器")
                    onStateChange?(.speech)
                }
            } else {
                speechSampleCount = 0
                // 在全双工模式下，不清空 speechBuffer，允许连续说话
                if !isTalkMode {
                    speechBuffer.removeAll()
                }
            }

        case .speech:
            speechBuffer.append(contentsOf: samples)
            if isSpeech {
                silenceSampleCount = 0
            } else {
                silenceSampleCount += samples.count

                // 检查是否满足静音时长（全双工和普通模式都适用）
                if silenceSampleCount >= minSilenceSamples {
                    emitSegment()  // 自动触发
                }
            }

        case .processing:
            // 正在处理上一轮对话，忽略新音频
            break
        }
    }

    private func emitSegment(autoTriggered: Bool = false) {
        let segment = speechBuffer
        let duration = Float(segment.count) / Float(config.sampleRate)
        print("[VAD] ✓ 语音段完成: \(segment.count) samples (\(String(format: "%.1f", duration))秒) \(autoTriggered ? "[自动触发]" : "[静音触发]")")

        // 在全双工模式下，不清空状态，保持监听
        if isTalkMode {
            state = .processing  // 标记正在处理，避免重复触发
            lastTriggerTime = Date()
        } else {
            speechBuffer.removeAll()
            rawRingBuffer.removeAll()
            speechSampleCount = 0
            silenceSampleCount = 0
            state = .silence
            onStateChange?(.silence)
        }

        if segment.count > config.sampleRate / 5 {
            onSpeechSegment?(segment)
        } else {
            print("[VAD] ⚠ 语音段太短，丢弃")
            if isTalkMode {
                // 太短，清空 buffer 并回到监听
                speechBuffer.removeAll()
                rawRingBuffer.removeAll()
                speechSampleCount = 0
                silenceSampleCount = 0
                state = .silence
                onStateChange?(.silence)
            }
        }
    }

    /// 完成一轮对话处理，恢复监听（由 VoicePipeline 调用）
    func resumeListening() {
        queue.async { [self] in
            guard isTalkMode else { return }
            print("[VAD] 处理完成，恢复监听")
            speechBuffer.removeAll()
            rawRingBuffer.removeAll()
            speechSampleCount = 0
            silenceSampleCount = 0
            state = .silence
            onStateChange?(.silence)
            lastTriggerTime = Date()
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