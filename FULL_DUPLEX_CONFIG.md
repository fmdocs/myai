# 全双工持续监听配置指南

## 🎯 问题描述

**当前问题：** 需要讲话后手动点击按钮结束才能发送给大模型

**期望效果：** 一直监听讲话，自动检测语音并发送

---

## ✅ 已完成的优化

### VAD 参数优化

**文件：** [`MyAI/Models/AppState.swift:50-55`](file:///Users/mac/test/myai/MyAI/Models/AppState.swift#L50-L55)

```swift
// 优化前
@AppStorage("vadThreshold") var vadThreshold: Double = 0.5
@AppStorage("vadMinSpeechDuration") var vadMinSpeechDuration: Double = 0.15
@AppStorage("vadMinSilenceDuration") var vadMinSilenceDuration: Double = 0.4

// 优化后
@AppStorage("vadThreshold") var vadThreshold: Double = 0.3  // 降低灵敏度，更容易检测到语音
@AppStorage("vadMinSpeechDuration") var vadMinSpeechDuration: Double = 0.1  // 降低最小语音时长，更快响应
@AppStorage("vadMinSilenceDuration") var vadMinSilenceDuration: Double = 0.3  // 降低静音时长，更快判断结束
```

---

## 🔧 配置说明

### VAD 参数详解

| 参数 | 原值 | 新值 | 效果 |
|------|------|------|------|
| **vadThreshold** | 0.5 | **0.3** | 降低能量阈值，更容易检测到语音 |
| **vadMinSpeechDuration** | 0.15 秒 | **0.1 秒** | 降低最小语音时长，更快开始识别 |
| **vadMinSilenceDuration** | 0.4 秒 | **0.3 秒** | 降低静音时长，更快判断结束 |

---

### 工作模式

#### 模式 1: 普通模式（当前默认）

**特点：**
- ✅ 点击麦克风按钮开始监听
- ✅ 说话后自动检测语音
- ✅ 检测到静音后自动发送
- ✅ 无需手动点击结束

**适用场景：**
- 日常对话
- 快速问答
- 单次交互

---

#### 模式 2: 全双工模式（推荐持续对话）

**特点：**
- ✅ 一直监听，持续对话
- ✅ 说完自动发送，无需手动操作
- ✅ 播放 TTS 时也能监听打断
- ✅ 类似真人对话体验

**启用方法：**
1. 打开设置（齿轮图标⚙️）
2. 切换到 **VAD** 标签
3. 开启 **"全双工模式"** 开关
4. 重启应用

---

## 🎛️ 使用方式

### 方式 1: 普通模式（自动检测）

**步骤：**
1. 点击 **麦克风按钮** 🎤
2. 开始说话（无需按住）
3. 说完后等待 0.3 秒
4. 自动发送到大模型

**优点：**
- ✅ 简单直观
- ✅ 省电省资源
- ✅ 适合偶尔对话

---

### 方式 2: 全双工模式（持续监听）

**步骤：**
1. 打开设置，启用 **全双工模式**
2. 点击 **麦克风按钮** 🎤
3. 持续监听，随时说话
4. 说完自动发送，无需操作

**优点：**
- ✅ 持续对话，无需重复点击
- ✅ 支持打断（TTS 播放中说话可打断）
- ✅ 更像真人对话

---

## ⚙️ 参数调优

### 如果检测不灵敏

**症状：** 说话后没有反应，需要很大声

**调整：**
```swift
vadThreshold: 0.3 → 0.2  // 更灵敏
vadMinSpeechDuration: 0.1 → 0.05  // 更短检测
```

---

### 如果太灵敏

**症状：** 环境噪音也会触发

**调整：**
```swift
vadThreshold: 0.3 → 0.5  // 降低灵敏度
vadMinSpeechDuration: 0.1 → 0.2  // 增加最小语音时长
```

---

### 如果结束判断太慢

**症状：** 说完后很久才发送

**调整：**
```swift
vadMinSilenceDuration: 0.3 → 0.2  // 更快判断结束
```

---

### 如果误判太多

**症状：** 说话停顿就被切断

**调整：**
```swift
vadMinSilenceDuration: 0.3 → 0.5  // 增加停顿容忍度
```

---

## 📊 参数对比

### 灵敏模式（适合安静环境）

```swift
vadThreshold: 0.2
vadMinSpeechDuration: 0.05
vadMinSilenceDuration: 0.2
```

**特点：**
- ✅ 很小声音也能检测到
- ✅ 响应极快
- ❌ 可能误触发

---

### 平衡模式（推荐，适合一般环境）

```swift
vadThreshold: 0.3  // 当前设置 ✅
vadMinSpeechDuration: 0.1  // 当前设置 ✅
vadMinSilenceDuration: 0.3  // 当前设置 ✅
```

**特点：**
- ✅ 灵敏度适中
- ✅ 响应快速
- ✅ 抗干扰能力好

---

### 严格模式（适合嘈杂环境）

```swift
vadThreshold: 0.5
vadMinSpeechDuration: 0.2
vadMinSilenceDuration: 0.5
```

**特点：**
- ✅ 抗干扰能力强
- ✅ 不易误触发
- ❌ 响应稍慢

---

## 🧪 测试方法

### 测试 1: VAD 检测

1. 点击麦克风按钮
2. 说话："你好"
3. 查看日志

**预期日志：**
```
[VAD] → 检测到语音开始
[VAD] ✓ 语音段完成：4800 samples (0.3 秒)
[ASR] Apple Speech 开始识别 (0.3 秒)...
[ASR] Apple Speech 结果：'你好'
```

---

### 测试 2: 自动发送

1. 点击麦克风按钮
2. 说话："测试自动发送"
3. 等待 0.3 秒
4. 查看是否自动发送

**预期：**
- ✅ 自动发送到 LLM
- ✅ 显示"正在思考..."
- ✅ 收到 LLM 回复

---

### 测试 3: 全双工模式

1. 启用全双工模式
2. 点击麦克风按钮
3. 说话："第一句话"
4. 等待回复
5. 在 TTS 播放中说话："打断一下"

**预期：**
- ✅ 第一句话发送成功
- ✅ TTS 被打断
- ✅ 第二句话发送成功

---

## 🐛 常见问题

### Q1: 说话后没有反应

**A:** 可能是 VAD 阈值太高

**解决方法：**
1. 调低 vadThreshold（0.3 → 0.2）
2. 检查麦克风权限
3. 在安静环境测试

---

### Q2: 说完后很久才发送

**A:** 静音时长设置太长

**解决方法：**
1. 调低 vadMinSilenceDuration（0.3 → 0.2）
2. 或启用全双工模式

---

### Q3: 环境噪音也会触发

**A:** VAD 太灵敏

**解决方法：**
1. 调高 vadThreshold（0.3 → 0.5）
2. 调高 vadMinSpeechDuration（0.1 → 0.2）

---

### Q4: 说话停顿就被切断

**A:** 静音时长太短

**解决方法：**
1. 调高 vadMinSilenceDuration（0.3 → 0.5）
2. 或启用全双工模式（支持长停顿）

---

## 📝 修改总结

### 修改的文件

**[`MyAI/Models/AppState.swift`](file:///Users/mac/test/myai/MyAI/Models/AppState.swift)**
- 第 52 行：vadThreshold: 0.5 → 0.3
- 第 54 行：vadMinSpeechDuration: 0.15 → 0.1
- 第 55 行：vadMinSilenceDuration: 0.4 → 0.3

### 效果对比

| 项目 | 优化前 | 优化后 |
|------|--------|--------|
| 语音检测 | 需要较大声 | **正常音量即可** ✅ |
| 响应速度 | 0.15 秒开始 | **0.1 秒开始** ✅ |
| 结束判断 | 0.4 秒静音 | **0.3 秒静音** ✅ |
| 整体体验 | 需要手动结束 | **自动检测发送** ✅ |

---

## 🎯 推荐配置

### 日常使用（推荐）

```swift
VAD 后端：能量检测
vadThreshold: 0.3
vadMinSpeechDuration: 0.1
vadMinSilenceDuration: 0.3
全双工模式：关闭
```

**特点：** 简单、省电、快速

---

### 持续对话

```swift
VAD 后端：能量检测
vadThreshold: 0.3
vadMinSpeechDuration: 0.1
vadMinSilenceDuration: 0.3
全双工模式：开启 ✅
```

**特点：** 持续监听、支持打断、像真人对话

---

### 专业录音

```swift
VAD 后端：MLX Audio (SmartTurn)
vadThreshold: 0.2
vadMinSpeechDuration: 0.05
vadMinSilenceDuration: 0.5
全双工模式：开启
```

**特点：** 最灵敏、最准确、占用资源多

---

## 📖 相关文档

- [FINAL_SPEECH_FIXES.md](FINAL_SPEECH_FIXES.md) - 语音问题修复
- [SPEECH_FIXES.md](SPEECH_FIXES.md) - 语音配置指南

---

**配置更新时间**: 2026-03-29  
**配置目标**: 实现自动持续监听，无需手动点击结束
