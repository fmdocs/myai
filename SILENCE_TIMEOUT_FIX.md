# 静音超时自动发送问题修复总结

## 问题概述

AI 语音助手在第一次交互后无法继续识别语音和静音自动发送文字给 LLM 的问题。

## 根因分析

### 问题 1: `restartListening()` 延迟导致音频数据丢失

**症状**：第一次交互后，AudioEngine 采集的音频数据无法传递到新的识别任务。

**原因**：
- `restartListening()` 中有 0.5 秒的 `DispatchQueue.main.asyncAfter` 延迟
- 在延迟期间，`recognitionRequest` 被设置为 `nil`
- AudioEngine 仍在采集音频并调用 `appendAudioBuffer()`，但由于 `recognitionRequest` 为 `nil`，这些新音频数据被丢弃

**修复**：
- 移除 0.5 秒延迟，改为立即重启
- 确保在创建新识别任务前，`recognitionRequest` 存在并可用

### 问题 2: "No speech detected" 错误导致无限重启

**症状**：系统持续报错 "No speech detected" 并不断重启，无法稳定工作。

**原因**：
- Apple Speech 框架在没有检测到语音时会返回 "No speech detected" 错误
- 该错误被当作严重错误处理，导致 `consecutiveErrors` 递增并触发重启
- 实际上这是正常现象（用户暂时没有说话），不应该触发重启

**修复**：
- 添加错误过滤逻辑，忽略包含 "No speech" 或 "speech detected" 的错误
- 此类错误直接返回，不增加错误计数，不触发重启

### 问题 3: 静音超时时间过长（5秒）

**症状**：用户停止说话后需要等待 5 秒才会自动发送，不符合自然对话节奏。

**原因**：`completionTimeout` 设置为 5.0 秒。

**修复**：将 `completionTimeout` 从 5.0 秒改为 2.0 秒。

### 问题 4: macOS 上 AVAudioSession 不可用

**症状**：编译错误，提示 AVAudioSession 相关 API 在 macOS 上不可用。

**原因**：AVAudioSession 是 iOS 特有的 API，macOS 不需要。

**修复**：移除 AudioEngine 中的 AVAudioSession 配置代码。

## 修改文件

### 1. `/Users/mac/test/myai/MyAI/Speech/StreamingASREngine.swift`

**修改内容**：
- 简化 `restartListening()` 函数，移除延迟，立即重启
- 添加错误过滤，忽略 "No speech detected" 错误
- 将静音超时时间从 5.0 秒改为 2.0 秒

**关键代码变更**：

```swift
// restartListening() - 简化为立即重启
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

// 错误处理 - 忽略 No speech detected
if let error = error {
    let errorDesc = error.localizedDescription
    print("[StreamingASR] 识别错误: \(errorDesc)")
    
    // 忽略 No speech detected 相关错误，这是正常的（暂时没检测到语音）
    if errorDesc.contains("No speech") || errorDesc.contains("speech detected") {
        print("[StreamingASR] 忽略 No speech detected 错误")
        return
    }
    // ... 其他错误处理
}

// 静音超时时间
private let completionTimeout: TimeInterval = 2.0  // 2 秒没有新结果就强制触发
```

### 2. `/Users/mac/test/myai/MyAI/Audio/AudioEngine.swift`

**修改内容**：
- 移除 macOS 上不可用的 AVAudioSession 配置
- 修改 `play()` 方法，避免停止整个 engine

**关键代码变更**：

```swift
// 移除 init() 中的 configureAudioSession() 调用
init() {
    engine.attach(playerNode)
}

// play() 方法 - 不停止整个 engine
if needReconnect {
    playerNode.stop()
    // 不停止 engine，只断开 playerNode
    engine.disconnectNodeOutput(playerNode)
    engine.connect(playerNode, to: engine.mainMixerNode, format: format)
    currentPlaybackFormat = format
}
```

## 完整流程

1. **用户开始说话**：AudioEngine 采集音频 → 传递给 StreamingASREngine
2. **实时识别**：StreamingASREngine 实时返回识别结果 → 更新 UI
3. **用户停止说话**：停止采集新结果 → 启动 2 秒超时计时器
4. **超时触发**：2 秒内无新结果 → 触发 `onSpeechCompleted` 回调
5. **发送到 LLM**：VoicePipeline 接收文字 → 调用 LLM → 流式返回回复
6. **TTS 播放**：LLM 回复 → TTS 播放语音
7. **自动重启监听**：TTS 播放完成 → 调用 `restartListening()` → 开始新一轮识别

## 验证要点

- ✅ 第一次语音交互正常
- ✅ LLM 回复完成后自动继续监听
- ✅ 静音超时（2秒）后自动触发发送
- ✅ 可以重复多次交互
- ✅ "No speech detected" 错误被正确忽略
- ✅ 音频数据在重启期间不丢失
