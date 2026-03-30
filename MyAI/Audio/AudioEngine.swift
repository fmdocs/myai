import AVFoundation
import Accelerate

/// AVAudioEngine 封装：麦克风采集 + 音频播放
final class AudioEngine {
    private let engine = AVAudioEngine()
    private let sampleRate: Double = 16000
    private let bufferSize: AVAudioFrameCount = 1024 // 降低缓冲区大小，提高实时性并减少内存占用

    /// 音频数据回调: (samples: [Float])
    var onAudioBuffer: (([Float]) -> Void)?
    /// 音量级别回调: (level: Float) 0.0~1.0
    var onAudioLevel: ((Float) -> Void)?

    private var isCapturing = false

    // 播放相关
    private let playerNode = AVAudioPlayerNode()
    private var isPlaying = false

    // 格式转换缓存
    private var cachedConverter: AVAudioConverter?
    private var cachedInputFormat: AVAudioFormat?
    private var targetFormat: AVAudioFormat?

    private var currentPlaybackFormat: AVAudioFormat?

    init() {
        engine.attach(playerNode)
        // 预先连接 playerNode 到输出，确保 AEC 有输出参考信号
        let defaultFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 24000,
            channels: 1,
            interleaved: false
        )
        if let fmt = defaultFormat {
            engine.connect(playerNode, to: engine.mainMixerNode, format: fmt)
            currentPlaybackFormat = fmt
        }
    }

    private var logRawCounter = 0

    /// 开始麦克风采集
    func startCapture() throws {
        guard !isCapturing else { return }

        let inputNode = engine.inputNode

        // 启用系统级回声消除（AEC）+ 自动增益控制（AGC）+ 噪声抑制（NS）
        // VoiceProcessingIO 会自动从麦克风信号中减去扬声器播放的信号，
        // 解决全双工对话中 TTS 声音被麦克风拾取导致循环的问题
        if !inputNode.isVoiceProcessingEnabled {
            do {
                try inputNode.setVoiceProcessingEnabled(true)
                print("[AudioEngine] ✅ Voice Processing (AEC/AGC/NS) 已启用")
            } catch {
                print("[AudioEngine] ⚠️ 无法启用 Voice Processing: \(error.localizedDescription)，继续使用普通模式")
            }
        }

        let nativeFormat = inputNode.outputFormat(forBus: 0)

        print("[AudioEngine] 原生输入格式: sampleRate=\(nativeFormat.sampleRate) channels=\(nativeFormat.channelCount)")

        // 目标格式: 16kHz mono Float32
        guard let tgtFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioEngineError.formatError
        }
        self.targetFormat = tgtFormat

        // 启用 VP 后 inputNode 格式可能变为 0Hz/0ch，
        // 此时需要用显式目标格式安装 tap
        let tapFormat: AVAudioFormat?
        if nativeFormat.sampleRate > 0 && nativeFormat.channelCount > 0 {
            tapFormat = nil  // 正常格式，让系统用原生格式
        } else {
            tapFormat = tgtFormat  // 异常格式，直接用目标 16kHz mono
            print("[AudioEngine] ⚠️ inputNode 格式异常(\(nativeFormat.sampleRate)Hz/ch\(nativeFormat.channelCount))，使用显式 16kHz mono 格式")
        }

        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: tapFormat) {
            [weak self] buffer, _ in
            guard let self = self, let targetFormat = self.targetFormat else { return }

            let bufferFormat = buffer.format

            // 先计算原始 buffer 能量用于调试
            self.logRawCounter += 1
            if self.logRawCounter % 200 == 1 {  // 降低日志频率，从每 50 次改为每 200 次
                let rawSamples = self.bufferToFloats(buffer)
                let rawEnergy = rawSamples.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(rawSamples.count, 1))
                let maxVal = rawSamples.max() ?? 0
                print("[AudioEngine] 原始 buffer: frames=\(buffer.frameLength) energy=\(String(format: "%.8f", rawEnergy)) max=\(String(format: "%.6f", maxVal)) fmt=\(bufferFormat.sampleRate)Hz/ch\(bufferFormat.channelCount)")
            }

            // 如果 buffer 格式就是目标格式，直接用
            if bufferFormat.sampleRate == targetFormat.sampleRate
                && bufferFormat.channelCount == targetFormat.channelCount {
                let samples = self.bufferToFloats(buffer)
                if !samples.isEmpty {
                    self.reportLevel(samples)
                    self.onAudioBuffer?(samples)
                }
                return
            }

            // 按需创建/更新 converter（当实际 buffer 格式变化时）
            let converter: AVAudioConverter
            if let cached = self.cachedConverter,
               let cachedFmt = self.cachedInputFormat,
               cachedFmt.sampleRate == bufferFormat.sampleRate
                && cachedFmt.channelCount == bufferFormat.channelCount
                && cachedFmt.commonFormat == bufferFormat.commonFormat {
                converter = cached
            } else {
                guard let newConverter = AVAudioConverter(from: bufferFormat, to: targetFormat) else {
                    print("[AudioEngine] 无法创建转换器: \(bufferFormat) → \(targetFormat)")
                    return
                }
                self.cachedConverter = newConverter
                self.cachedInputFormat = bufferFormat
                converter = newConverter
                print("[AudioEngine] 创建新转换器: \(bufferFormat.sampleRate)Hz ch\(bufferFormat.channelCount) fmt\(bufferFormat.commonFormat.rawValue) → \(targetFormat.sampleRate)Hz ch\(targetFormat.channelCount)")
            }

            // 计算输出帧数
            let ratio = targetFormat.sampleRate / bufferFormat.sampleRate
            let outputFrameCapacity = max(AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1, 1)
            guard let convertedBuffer = AVAudioPCMBuffer(
                pcmFormat: targetFormat,
                frameCapacity: outputFrameCapacity
            ) else { return }

            var error: NSError?
            var consumed = false
            // 注意: 不要调用 converter.reset()，它会清空重采样状态导致输出全零
            let status = converter.convert(to: convertedBuffer, error: &error) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            if let error = error {
                print("[AudioEngine] 转换错误: \(error)")
                return
            }

            guard status != .error else { return }

            let samples = self.bufferToFloats(convertedBuffer)
            if !samples.isEmpty {
                self.reportLevel(samples)
                self.onAudioBuffer?(samples)
            }
        }

        try engine.start()
        isCapturing = true
        print("[AudioEngine] 采集已启动 ✓")
    }

    /// 停止麦克风采集
    func stopCapture() {
        guard isCapturing else { return }
        engine.inputNode.removeTap(onBus: 0)
        // 注意：不调用 engine.stop()，因为播放可能还在进行
        // engine 在没有 tap 且不播放时会自动空转
        isCapturing = false
        cachedConverter = nil
        cachedInputFormat = nil
    }

    /// 播放 PCM 音频数据
    func play(samples: [Float], sampleRate: Int, completion: (() -> Void)? = nil) {
        guard !samples.isEmpty else {
            completion?()
            return
        }

        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(sampleRate),
            channels: 1,
            interleaved: false
        ) else {
            completion?()
            return
        }

        let frameCount = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            completion?()
            return
        }
        buffer.frameLength = frameCount

        if let channelData = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { src in
                channelData.initialize(from: src.baseAddress!, count: samples.count)
            }
        }

        // 如果格式变了，重新连接 playerNode
        let needReconnect = currentPlaybackFormat == nil ||
            abs(currentPlaybackFormat!.sampleRate - format.sampleRate) > 0.1 ||
            currentPlaybackFormat!.channelCount != format.channelCount

        if needReconnect {
            playerNode.stop()

            // 不停止 engine，只断开 playerNode
            engine.disconnectNodeOutput(playerNode)
            engine.connect(playerNode, to: engine.mainMixerNode, format: format)
            currentPlaybackFormat = format
            print("[AudioEngine] playerNode 重连: \(format.sampleRate)Hz ch\(format.channelCount)")
        }

        playerNode.scheduleBuffer(buffer) {
            DispatchQueue.main.async {
                completion?()
            }
        }

        if !playerNode.isPlaying {
            playerNode.play()
        }

        isPlaying = true
        print("[AudioEngine] 开始播放: \(samples.count) samples, \(sampleRate)Hz")
    }

    /// 停止播放并清空队列
    func stopPlayback() {
        playerNode.stop()
        isPlaying = false
    }

    private func reportLevel(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        // RMS -> dB -> 归一化到 0~1
        let sumOfSquares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        let rms = sqrt(sumOfSquares / Float(samples.count))
        // 映射到 0~1（-60dB ~ 0dB 范围）
        let db = 20 * log10(max(rms, 1e-7))
        let normalized = max(0, min(1, (db + 60) / 60))
        onAudioLevel?(normalized)
    }

    private func bufferToFloats(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channelData = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channelData, count: Int(buffer.frameLength)))
    }

    enum AudioEngineError: Error, LocalizedError {
        case formatError
        var errorDescription: String? {
            switch self {
            case .formatError: return "无法创建音频格式"
            }
        }
    }
}

