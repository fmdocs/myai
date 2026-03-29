import Foundation
import Speech
import AVFoundation

/// 流式 ASR 引擎 - 使用 Apple Speech 实现真正的实时语音识别
/// 支持全双工模式：持续监听、实时识别、打断恢复
final class StreamingASREngine {
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechAuthorized = false
    private let sampleRate: Int = 16000
    
    /// 实时识别结果回调: (text: String, isFinal: Bool)
    var onResult: ((String, Bool) -> Void)?
    
    /// 用户讲完回调（基于静音检测）
    var onSpeechCompleted: ((String) -> Void)?
    
    /// 识别错误回调
    var onError: ((Error) -> Void)?
    
    /// 识别开始回调
    var onStart: (() -> Void)?
    
    /// 识别结束回调
    var onEnd: (() -> Void)?
    
    /// 静音检测相关
    private var lastSpeechTime: Date = Date()
    private var lastRecognizedText: String = ""
    private var isProcessingCompleted = false
    private var consecutiveErrors = 0
    private let maxConsecutiveErrors = 3
    private var isRestarting = false  // 防止重复重启

    /// 超时回退机制
    private var lastResultTime: Date = Date()
    private var completionCheckTimer: Timer?
    private let completionTimeout: TimeInterval = 2.0  // 2 秒没有新结果就强制触发
    
    init() {}
    
    /// 初始化流式识别器
    func initialize(language: String = "zh-Hans") {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: language))
        
        // 请求授权
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                self?.speechAuthorized = (status == .authorized)
                print("[StreamingASR] Apple Speech 流式识别授权：\(status.rawValue)")
            }
        }
        
        print("[StreamingASR] Apple Speech 流式识别器已创建 (语言: \(language))")
    }
    
    /// 开始持续监听和识别
    func startListening() {
        print("[StreamingASR] startListening() 被调用, isRestarting=\(isRestarting), recognitionTask=\(recognitionTask != nil)")

        // 如果正在重启中，不允许开始新识别
        if isRestarting {
            print("[StreamingASR] 正在重启中，忽略 startListening")
            return
        }

        // 如果还没授权，先请求授权
        if !speechAuthorized {
            print("[StreamingASR] 等待语音识别授权...")
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                DispatchQueue.main.async {
                    self?.speechAuthorized = (status == .authorized)
                    print("[StreamingASR] Apple Speech 流式识别授权：\(status.rawValue)")
                    if self?.speechAuthorized == true {
                        self?.startListening()
                    }
                }
            }
            return
        }
        
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            print("[StreamingASR] 识别器不可用")
            return
        }
        
        // 重置状态
        print("[StreamingASR] 重置状态: isProcessingCompleted=false, lastRecognizedText='', completionCheckTimer=\(completionCheckTimer != nil)")
        lastSpeechTime = Date()
        lastRecognizedText = ""
        isProcessingCompleted = false
        lastResultTime = Date()
        
        // 启动/重启完成检查计时器
        startCompletionCheck()
        
        // 取消之前的识别任务
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        
        // 创建新的识别请求
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let request = recognitionRequest else {
            print("[StreamingASR] 无法创建识别请求")
            return
        }
        
        // 配置为实时识别
        request.shouldReportPartialResults = true  // 实时返回部分结果
        request.requiresOnDeviceRecognition = false
        
        print("[StreamingASR] 开始流式识别...")
        onStart?()
        
        // 开始识别任务
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }

            if self.isRestarting {
                print("[StreamingASR] recognitionTask 回调: isRestarting=true，忽略")
                return
            }

            if let error = error {
                let errorDesc = error.localizedDescription
                print("[StreamingASR] 识别错误: \(errorDesc)")
                
                // 忽略 No speech detected 相关错误，这是正常的（暂时没检测到语音）
                if errorDesc.contains("No speech") || errorDesc.contains("speech detected") {
                    print("[StreamingASR] 忽略 No speech detected 错误")
                    return
                }
                
                self.stopCompletionCheck()
                self.consecutiveErrors += 1

                // 如果连续错误太多，停止自动重启
                if self.consecutiveErrors >= self.maxConsecutiveErrors {
                    print("[StreamingASR] 连续错误过多 (\(self.consecutiveErrors))，停止自动重启")
                    self.onError?(error)
                    return
                }

                self.onError?(error)

                // 出错后延迟重启，给服务恢复时间
                let delay = min(Double(self.consecutiveErrors) * 2.0, 5.0)  // 2, 4, 6...秒，最多 6 秒
                print("[StreamingASR] 延迟 \(delay) 秒后重启...")
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    self.restartListening()
                }
                return
            }
            
            // 成功收到结果，重置错误计数
            self.consecutiveErrors = 0
            
            guard let result = result else { return }
            
            // 启动完成检查计时器（第一次收到结果时）
            if self.completionCheckTimer == nil {
                self.startCompletionCheck()
            }
            
            let text = result.bestTranscription.formattedString
            let isFinal = result.isFinal
            
            // 更新最后识别时间和文本
            if !text.isEmpty {
                self.lastSpeechTime = Date()
                self.lastResultTime = Date()
                self.lastRecognizedText = text
            }
            
            // 实时返回部分结果
            if !text.isEmpty {
                print("[StreamingASR] 识别结果: '\(text)' (isFinal: \(isFinal))")
                self.onResult?(text, isFinal)
            }
            
            // 如果是最终结果
            if isFinal && !text.isEmpty && !self.isProcessingCompleted {
                print("[StreamingASR] 识别完成 (Apple isFinal): '\(text)'")
                self.isProcessingCompleted = true
                self.stopCompletionCheck()
                self.onSpeechCompleted?(text)
            }
        }
    }
    
    /// 开始完成检查计时器
    private func startCompletionCheck() {
        stopCompletionCheck()
        print("[StreamingASR] 启动完成检查 Timer")
        if Thread.isMainThread {
            completionCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.checkCompletion()
            }
        } else {
            DispatchQueue.main.sync {
                completionCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    self?.checkCompletion()
                }
            }
        }
    }
    
    /// 停止完成检查计时器
    private func stopCompletionCheck() {
        if Thread.isMainThread {
            completionCheckTimer?.invalidate()
            completionCheckTimer = nil
        } else {
            DispatchQueue.main.sync {
                completionCheckTimer?.invalidate()
                completionCheckTimer = nil
            }
        }
    }
    
    /// 检查是否超时（回退机制）
    private func checkCompletion() {
        let timeSinceLastResult = Date().timeIntervalSince(lastResultTime)
        print("[StreamingASR] checkCompletion: timeSince=\(String(format: "%.1f", timeSinceLastResult))秒, timeout=\(completionTimeout)秒, text='\(lastRecognizedText)', processing=\(isProcessingCompleted), timer=\(completionCheckTimer != nil)")

        // 如果超时，有文本，且尚未处理，强制触发完成
        if timeSinceLastResult >= completionTimeout && !lastRecognizedText.isEmpty && !isProcessingCompleted {
            print("[StreamingASR] 超时强制触发 (\(String(format: "%.1f", timeSinceLastResult))秒)，文本: '\(lastRecognizedText)'")
            isProcessingCompleted = true
            stopCompletionCheck()

            // 立即停止识别任务，避免继续返回结果
            recognitionTask?.cancel()
            recognitionTask = nil
            recognitionRequest?.endAudio()
            recognitionRequest = nil

            lastResultTime = Date()  // 重置，避免重复触发

            let completedText = lastRecognizedText
            DispatchQueue.main.async { [weak self] in
                self?.onSpeechCompleted?(completedText)
            }
        } else if isProcessingCompleted && completionCheckTimer != nil {
            // 如果已经处理完成但 Timer 还在运行，停止 Timer
            print("[StreamingASR] processing=true 但 Timer 仍在运行，停止 Timer")
            stopCompletionCheck()
        }
    }
    
    /// 停止监听
    func stopListening() {
        print("[StreamingASR] 停止流式识别, isProcessingCompleted=\(isProcessingCompleted)")
        
        // 停止计时器
        stopCompletionCheck()
        
        // 保存待处理的文本
        let pendingText = lastRecognizedText
        let wasProcessing = !isProcessingCompleted
        
        // 重置所有状态
        isProcessingCompleted = false
        lastRecognizedText = ""
        lastSpeechTime = Date()
        lastResultTime = Date()
        
        // 停止识别任务
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        
        // 如果有未处理的文本，触发完成回调
        if !pendingText.isEmpty && wasProcessing {
            print("[StreamingASR] 停止前有未处理文本，触发完成: '\(pendingText)'")
            DispatchQueue.main.async { [weak self] in
                self?.onSpeechCompleted?(pendingText)
            }
        }
        
        onEnd?()
    }
    
    /// 重启监听（用于打断后恢复）
    func restartListening() {
        if isRestarting {
            print("[StreamingASR] restartListening 正在执行中，跳过重复调用")
            return
        }

        isRestarting = true
        print("[StreamingASR] restartListening() 被调用")

        // 首先停止所有计时器和任务
        stopCompletionCheck()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil

        // 重置错误计数
        consecutiveErrors = 0

        // 立即重置所有状态，准备新识别
        self.isRestarting = false
        self.isProcessingCompleted = false
        self.lastRecognizedText = ""
        self.lastSpeechTime = Date()
        self.lastResultTime = Date()

        print("[StreamingASR] restartListening 执行，开始新识别")
        self.startListening()
    }
    
    /// 传入音频数据（实时）
    func appendAudioBuffer(_ samples: [Float]) {
        guard let request = recognitionRequest else { return }
        
        // 将 Float 数组转换为 PCM buffer
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(sampleRate),
            channels: 1,
            interleaved: false
        ) else { return }
        
        let frameCount = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        
        buffer.frameLength = frameCount
        if let channelData = buffer.floatChannelData?[0] {
            samples.withUnsafeBufferPointer { src in
                channelData.initialize(from: src.baseAddress!, count: samples.count)
            }
        }
        
        request.append(buffer)
    }
    
    /// 清理资源
    func cleanup() {
        stopListening()
        speechRecognizer = nil
    }
}
