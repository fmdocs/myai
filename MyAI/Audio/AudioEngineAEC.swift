import AVFoundation
import Accelerate

/// 带有系统级回声消除（AEC）的音频引擎
/// 使用 macOS 的 VoiceProcessingIO AudioUnit 实现硬件加速的回声消除
final class AudioEngineAEC {
    private var audioUnit: AudioUnit?
    private let sampleRate: Double = 16000
    private let bufferSize: AVAudioFrameCount = 1024

    /// 音频数据回调: (samples: [Float])
    var onAudioBuffer: (([Float]) -> Void)?
    /// 音量级别回调: (level: Float) 0.0~1.0
    var onAudioLevel: ((Float) -> Void)?

    private var isCapturing = false

    // 播放相关
    private let playerNode = AVAudioPlayerNode()
    private let engine = AVAudioEngine()
    private var isPlaying = false
    private var currentPlaybackFormat: AVAudioFormat?

    init() {
        engine.attach(playerNode)
    }

    /// 开始麦克风采集（带 AEC）
    func startCapture() throws {
        guard !isCapturing else { return }

        print("[AudioEngineAEC] 🎤 启动带 AEC 的音频采集...")

        // 创建 VoiceProcessingIO AudioUnit
        var componentDescription = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_VoiceProcessingIO,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )

        guard let component = AudioComponentFindNext(nil, &componentDescription) else {
            print("[AudioEngineAEC] ❌ 无法找到 VoiceProcessingIO 组件，回退到普通模式")
            try startCaptureWithoutAEC()
            return
        }

        var status = AudioComponentInstanceNew(component, &audioUnit)
        guard status == noErr, let unit = audioUnit else {
            print("[AudioEngineAEC] ❌ 无法创建 VoiceProcessingIO 实例: \(status)，回退到普通模式")
            try startCaptureWithoutAEC()
            return
        }

        // 配置音频格式：16kHz mono Float32
        var audioFormat = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 32,
            mReserved: 0
        )

        // 设置输出格式（从输入元素输出）
        status = AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output,
            1,
            &audioFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )

        if status != noErr {
            print("[AudioEngineAEC] ⚠️ 设置输出格式失败: \(status)")
        }

        // 启用输入
        var enableIO: UInt32 = 1
        status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input,
            1,
            &enableIO,
            UInt32(MemoryLayout<UInt32>.size)
        )

        if status != noErr {
            print("[AudioEngineAEC] ⚠️ 启用输入失败: \(status)")
        }

        // 禁用输出（我们只需要输入）
        enableIO = 0
        status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output,
            0,
            &enableIO,
            UInt32(MemoryLayout<UInt32>.size)
        )

        // 设置音频回调
        var callbackStruct = AURenderCallbackStruct(
            inputProc: audioInputCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )

        status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_SetInputCallback,
            kAudioUnitScope_Global,
            0,
            &callbackStruct,
            UInt32(MemoryLayout<AURenderCallbackStruct>.size)
        )

        if status != noErr {
            print("[AudioEngineAEC] ⚠️ 设置回调失败: \(status)")
        }

        // 初始化 AudioUnit
        status = AudioUnitInitialize(unit)
        if status != noErr {
            print("[AudioEngineAEC] ❌ 初始化 AudioUnit 失败: \(status)")
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
            try startCaptureWithoutAEC()
            return
        }

        // 启动 AudioUnit
        status = AudioOutputUnitStart(unit)
        if status != noErr {
            print("[AudioEngineAEC] ❌ 启动 AudioUnit 失败: \(status)")
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
            try startCaptureWithoutAEC()
            return
        }

        isCapturing = true
        print("[AudioEngineAEC] ✅ VoiceProcessingIO 已启动（AEC + AGC + NS）")
    }

    /// 回退方案：不带 AEC 的普通采集
    private func startCaptureWithoutAEC() throws {
        print("[AudioEngineAEC] 使用普通音频采集模式")

        let inputNode = engine.inputNode
        let nativeFormat = inputNode.outputFormat(forBus: 0)

        print("[AudioEngineAEC] 原生输入格式: sampleRate=\(nativeFormat.sampleRate) channels=\(nativeFormat.channelCount)")

        guard let tgtFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioEngineError.formatError
        }

        inputNode.installTap(onBus: 0, bufferSize: bufferSize, format: nil) {
            [weak self] buffer, _ in
            guard let self = self else { return }

            let samples = self.bufferToFloats(buffer)
            if !samples.isEmpty {
                self.reportLevel(samples)
                self.onAudioBuffer?(samples)
            }
        }

        try engine.start()
        isCapturing = true
        print("[AudioEngineAEC] 普通采集已启动 ✓")
    }

    /// 停止麦克风采集
    func stopCapture() {
        guard isCapturing else { return }

        if let unit = audioUnit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
            print("[AudioEngineAEC] VoiceProcessingIO 已停止")
        }

        engine.inputNode.removeTap(onBus: 0)
        isCapturing = false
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

        let needReconnect = currentPlaybackFormat == nil ||
            abs(currentPlaybackFormat!.sampleRate - format.sampleRate) > 0.1 ||
            currentPlaybackFormat!.channelCount != format.channelCount

        if needReconnect {
            playerNode.stop()
            engine.disconnectNodeOutput(playerNode)
            engine.connect(playerNode, to: engine.mainMixerNode, format: format)
            currentPlaybackFormat = format
            print("[AudioEngineAEC] playerNode 重连: \(format.sampleRate)Hz ch\(format.channelCount)")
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
        print("[AudioEngineAEC] 开始播放: \(samples.count) samples, \(sampleRate)Hz")
    }

    /// 停止播放并清空队列
    func stopPlayback() {
        playerNode.stop()
        isPlaying = false
    }

    // MARK: - Private Helpers

    private func reportLevel(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        let sumOfSquares = samples.reduce(Float(0)) { $0 + $1 * $1 }
        let rms = sqrt(sumOfSquares / Float(samples.count))
        let db = 20 * log10(max(rms, 1e-7))
        let normalized = max(0, min(1, (db + 60) / 60))
        onAudioLevel?(normalized)
    }

    private func bufferToFloats(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channelData = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channelData, count: Int(buffer.frameLength)))
    }

    /// AudioUnit 回调函数
    private static let audioInputCallback: AURenderCallback = { (
        inRefCon,
        ioActionFlags,
        inTimeStamp,
        inBusNumber,
        inNumberFrames,
        ioData
    ) -> OSStatus in
        let `self` = Unmanaged<AudioEngineAEC>.fromOpaque(inRefCon).takeUnretainedValue()

        guard let unit = self.audioUnit else { return noErr }

        // 准备缓冲区
        var bufferList = AudioBufferList()
        bufferList.mNumberBuffers = 1
        bufferList.mBuffers.mNumberChannels = 1
        bufferList.mBuffers.mDataByteSize = UInt32(inNumberFrames * 4)
        bufferList.mBuffers.mData = malloc(Int(inNumberFrames * 4))

        defer {
            free(bufferList.mBuffers.mData)
        }

        // 从 AudioUnit 获取输入数据
        var status = AudioUnitRender(
            unit,
            ioActionFlags,
            inTimeStamp,
            inBusNumber,
            inNumberFrames,
            &bufferList
        )

        guard status == noErr else {
            print("[AudioEngineAEC] AudioUnitRender 失败: \(status)")
            return status
        }

        // 转换为 Float 数组
        let sampleCount = Int(inNumberFrames)
        let samples = Array(UnsafeBufferPointer(
            start: bufferList.mBuffers.mData?.assumingMemoryBound(to: Float.self),
            count: sampleCount
        ))

        // 回调
        if !samples.isEmpty {
            self.reportLevel(samples)
            self.onAudioBuffer?(samples)
        }

        return noErr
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
