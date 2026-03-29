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
    }

    private var logRawCounter = 0

    /// 开始麦克风采集
    func startCapture() throws {
        guard !isCapturing else { return }

        let inputNode = engine.inputNode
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

        // 传 nil 让系统用硬件原生格式，避免内部转换导致通道数不匹配崩溃
        // 转换在回调中按需完成
        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: nil) {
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

