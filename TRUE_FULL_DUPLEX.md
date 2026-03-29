# 真正的全双工模式 - 自动持续监听

## ✅ 已完成的修改

### 问题：之前需要手动触发

**之前的问题：**
- ❌ 需要点击按钮开始录音
- ❌ 说完后需要调用 flush() 才触发
- ❌ 处理完成后回到 idle 状态，停止监听

**现在的解决方案：**
- ✅ 点击一次麦克风后持续监听
- ✅ 说完自动触发（检测到静音即发送）
- ✅ 处理完成后自动恢复监听
- ✅ 无需任何手动操作

---

## 🔧 修改内容

### 修改 1: VAD 自动触发

**文件：** [`MyAI/Audio/VADProcessor.swift:156-159`](file:///Users/mac/test/myai/MyAI/Audio/VADProcessor.swift#L156-L159)

```swift
// 修改前
if isTalkMode {
    // 全双工模式：继续积累，由定时器检查
} else {
    if silenceSampleCount >= minSilenceSamples {
        emitSegment()
    }
}

// 修改后
// 检查是否满足静音时长（全双工和普通模式都适用）
if silenceSampleCount >= minSilenceSamples {
    emitSegment()  // 自动触发
}
```

**效果：**
- ✅ 无论是否全双工模式，检测到静音后自动触发
- ✅ 无需手动调用 flush()
- ✅ 自动发送到 ASR → LLM → TTS

---

### 修改 2: 处理完成后自动恢复监听

**文件：** [`MyAI/Pipeline/VoicePipeline.swift:477-489`](file:///Users/mac/test/myai/MyAI/Pipeline/VoicePipeline.swift#L477-L489)

```swift
// 修改前
if self.appState?.isTalkMode == true {
    self.appState?.status = .listening
    self.vad.resumeListening()
} else {
    self.appState?.status = .idle  // ❌ 停止监听
}

// 修改后
if self.appState?.isTalkMode == true {
    self.appState?.status = .listening
    self.vad.resumeListening()
} else {
    // 普通模式：也恢复监听，允许连续对话
    self.appState?.status = .listening
    self.appState?.statusText = "录音中..."
    self.vad.resumeListening()  // ✅ 继续监听
}
```

**效果：**
- ✅ 处理完成后不停止监听
- ✅ 可以连续说话，无需重复点击
- ✅ 真正实现持续对话

---

## 🎯 工作流程

### 完整流程（自动）

```
1. 点击麦克风按钮 🎤
   ↓
2. 开始监听（持续运行）
   ↓
3. 检测到语音（能量 > 0.3）
   ↓
4. 累积语音（≥0.1 秒）
   ↓
5. 检测到静音（≥0.3 秒）
   ↓ [自动触发]
6. 发送到 ASR 识别
   ↓
7. 发送到 LLM 生成
   ↓
8. TTS 播放回复
   ↓
9. 播放完成后自动恢复监听 ← 回到步骤 2
```

**关键改进：**
- ✅ 步骤 5 自动触发（无需手动）
- ✅ 步骤 9 自动恢复监听（无需点击）

---

## 🎛️ 使用方式

### 方式 1: 普通持续监听（推荐）

**步骤：**
1. **点击一次麦克风按钮** 🎤
2. **开始说话**（无需按住）
3. **说完等待 0.3 秒**
4. **自动发送**
5. **等待回复播放**
6. **继续说话**（无需再次点击）
7. 重复步骤 3-6

**特点：**
- ✅ 简单直观
- ✅ 持续对话
- ✅ 自动触发
- ✅ 无需重复点击

---

### 方式 2: 全双工模式（支持打断）

**启用方法：**
1. 打开设置（齿轮图标⚙️）
2. 切换到 **VAD** 标签
3. 开启 **"全双工模式"** 开关
4. 点击麦克风按钮

**特点：**
- ✅ 持续监听
- ✅ 支持打断（TTS 播放中说话可打断）
- ✅ 更像真人对话

---

## 📊 状态变化

### 之前的状态流程

```
idle → listening → processing → idle (停止监听)
                                    ↑
                               需要重新点击
```

### 现在的状态流程

```
点击麦克风
    ↓
listening ←────────────────────┐
    ↓                          │
processing (检测到语音)         │
    ↓                          │
speaking (LLM 生成 + TTS 播放)   │
    ↓                          │
listening (播放完成) ──────────┘ [自动恢复]
```

**关键：** 播放完成后自动回到 listening，无需用户操作！

---

## 🧪 测试方法

### 测试 1: 单次对话

1. **点击麦克风按钮** 🎤
2. **说话**："你好"
3. **等待 0.3 秒**
4. **查看结果**

**预期：**
- ✅ 自动显示文字
- ✅ 自动发送到 LLM
- ✅ 收到回复
- ✅ 自动播放语音

---

### 测试 2: 连续对话（关键测试）

1. **点击麦克风按钮** 🎤（只点击一次）
2. **说话**："第一句话"
3. **等待回复播放完成**
4. **继续说话**："第二句话"（无需再次点击）
5. **等待回复播放完成**
6. **继续说话**："第三句话"

**预期：**
- ✅ 每句话都自动发送
- ✅ 每句话都收到回复
- ✅ **全程无需再次点击麦克风** ✅

---

### 测试 3: 查看日志

在 Xcode 控制台查看：

**正常日志：**
```
[Pipeline] 麦克风采集已启动
[VAD] → 检测到语音开始
[VAD] ✓ 语音段完成：4800 samples (0.3 秒) [自动触发]
[ASR] Apple Speech 开始识别 (0.3 秒)...
[ASR] Apple Speech 结果：'你好'
[Pipeline] 开始调用 LLM...
[Pipeline] LLM 完成，共 13 tokens
[Pipeline] speakText: '你好！我是 AI 助手...'
[Pipeline] TTS 播放完成
[Pipeline] 处理完成，恢复监听  // ← 关键：自动恢复
[VAD] → 检测到语音开始  // ← 可以继续说话
```

---

## ⚙️ 参数调优

### 如果触发太慢

**症状：** 说完后很久才发送

**调整：**
```swift
vadMinSilenceDuration: 0.3 → 0.2  // 更快判断结束
```

---

### 如果误触发

**症状：** 说话停顿就被切断

**调整：**
```swift
vadMinSilenceDuration: 0.3 → 0.5  // 增加停顿容忍度
```

---

### 如果检测不灵敏

**症状：** 需要很大声才触发

**调整：**
```swift
vadThreshold: 0.3 → 0.2  // 更灵敏
```

---

## 🐛 常见问题

### Q1: 还是要点击按钮才能说话

**A:** 这是正常的。点击一次麦克风后，就会持续监听。

**正确用法：**
1. 点击一次麦克风 🎤
2. 开始说话
3. 说完等待自动发送
4. 继续说话（无需再次点击）

---

### Q2: 说完后没有自动发送

**A:** 可能是静音时长设置太长

**解决方法：**
1. 调低 vadMinSilenceDuration（0.3 → 0.2）
2. 或检查 VAD 日志，确认是否检测到静音

---

### Q3: 播放完成后没有恢复监听

**A:** 检查日志中是否有"恢复监听"

**解决方法：**
1. 查看日志：`[Pipeline] 处理完成，恢复监听`
2. 如果没有，可能是代码未更新
3. 重启应用

---

### Q4: 如何停止监听

**A:** 再次点击麦克风按钮

**方法：**
- 点击麦克风按钮 🎤（切换状态）
- 或关闭应用

---

## 📝 修改总结

### 修改的文件

1. **[`MyAI/Audio/VADProcessor.swift`](file:///Users/mac/test/myai/MyAI/Audio/VADProcessor.swift)**
   - 第 156-159 行：移除全双工特殊判断，统一自动触发

2. **[`MyAI/Pipeline/VoicePipeline.swift`](file:///Users/mac/test/myai/MyAI/Pipeline/VoicePipeline.swift)**
   - 第 477-489 行：处理完成后自动恢复监听

### 效果对比

| 项目 | 修改前 | 修改后 |
|------|--------|--------|
| 触发方式 | 需要 flush() | **自动触发** ✅ |
| 恢复监听 | 回到 idle 停止 | **自动恢复** ✅ |
| 连续对话 | 需要重复点击 | **一次点击持续** ✅ |
| 用户体验 | 半自动 | **全自动** ✅ |

---

## 🎯 推荐配置

### 日常使用（推荐）

```swift
VAD 后端：能量检测
vadThreshold: 0.3
vadMinSpeechDuration: 0.1
vadMinSilenceDuration: 0.3
全双工模式：关闭（或开启，都支持自动触发）
```

**使用方法：**
1. 点击一次麦克风
2. 持续对话，无需重复点击
3. 说完自动发送

---

### 真·全双工（支持打断）

```swift
VAD 后端：能量检测
vadThreshold: 0.3
vadMinSpeechDuration: 0.1
vadMinSilenceDuration: 0.3
全双工模式：开启 ✅
```

**使用方法：**
1. 开启全双工模式
2. 点击一次麦克风
3. 持续对话，支持打断 TTS

---

## 📖 相关文档

- [FULL_DUPLEX_CONFIG.md](FULL_DUPLEX_CONFIG.md) - 全双工配置指南
- [FINAL_SPEECH_FIXES.md](FINAL_SPEECH_FIXES.md) - 语音问题修复

---

**修改完成时间**: 2026-03-29  
**修改目标**: 实现真正的自动持续监听，无需手动触发
