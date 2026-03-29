# 全双工流式交流系统 - 技术说明

## 🎯 功能概述

### 什么是全双工流式交流？

**全双工（Full Duplex）** 意思是双向同时通信。在语音助手场景中：
- **用户说话时**：AI 可以同时监听、识别、响应
- **AI 说话时**：用户可以随时打断
- **AI 说完后**：自动继续监听，无需用户操作

**流式（Streaming）** 意思是实时处理：
- 语音实时识别，不需要等说完
- LLM 逐字输出，不需要等全部生成
- TTS 边合成边播放，不需要等全部读完

---

## ✅ 已实现的功能

### 1. 持续实时监听 ✅

**之前的问题：**
- ❌ 需要手动触发
- ❌ 需要说完才识别

**现在的实现：**
- ✅ 点击一次，持续监听
- ✅ 实时识别，实时反馈

**实现文件：**
- `StreamingASREngine.swift` - Apple Speech 流式识别
- `VoicePipeline.swift` - 全双工模式集成

---

### 2. 实时语音识别 ✅

**实现方式：**
- 使用 Apple Speech 的 `SFSpeechRecognizer`
- 设置 `shouldReportPartialResults = true`
- 实时返回识别结果

**特点：**
- 边说边识别
- 无需等待说完
- 识别完成自动触发处理

---

### 3. 打断功能 ✅

**打断触发条件：**
1. 用户开始说话时，检测到新语音
2. 立即打断当前 AI 的 TTS 播放
3. 取消当前 LLM 生成任务

**打断流程：**
```
用户说话 → 检测到 → 打断 TTS → 取消 LLM → 处理新输入
```

**实现位置：**
```swift
// StreamingASREngine 实时检测
streamingASR?.onResult = { text, isFinal in
    if self.isSpeaking {  // AI 正在说话
        self.interruptCurrentResponse()  // 打断
    }
}
```

---

### 4. 自动恢复监听 ✅

**恢复触发条件：**
1. LLM 回复完成
2. TTS 播放完成
3. ASR 识别出错自动重试

**恢复流程：**
```
LLM 完成 → TTS 播放完成 → 继续监听 → 等待用户说话
```

**实现位置：**
```swift
// LLM 回复完成后自动继续监听
if self.isDuplexMode {
    self.streamingASR?.startListening()
}
```

---

### 5. 不间断交流 ✅

**完整交流流程：**
```
1. 用户: "你好"
   ↓ (实时识别)
2. AI: "你好，我是AI助手"
   ↓ (TTS 播放)
3. 用户: "你是谁" (可在 AI 说话时打断)
   ↓ (打断 → 新输入)
4. AI: "我是..."
   ↓
5. 继续监听 → 等待下一句话
```

---

## 🔧 技术架构

### 核心组件

#### 1. StreamingASREngine

**功能：**
- Apple Speech 流式识别封装
- 实时返回识别结果
- 自动重启容错

**关键代码：**
```swift
// 创建识别请求，设置为实时返回
request.shouldReportPartialResults = true

// 开始识别任务
recognitionTask = recognizer.recognitionTask(with: request) { result, error in
    // 实时返回结果
    if let result = result {
        let text = result.bestTranscription.formattedString
        let isFinal = result.isFinal
        onResult?(text, isFinal)
    }
}
```

#### 2. VoicePipeline

**功能：**
- 模式切换（普通/全双工）
- 音频管理
- LLM/TTS 协调

**关键代码：**
```swift
// 全双工模式
if isDuplexMode {
    streamingASR.startListening()  // 启动流式 ASR
} else {
    audioEngine.startCapture()      // 启动 VAD
}
```

#### 3. AudioEngine

**功能：**
- 麦克风音频采集
- 音频格式转换
- 音频数据回调

---

## 📊 模式对比

### 普通模式 vs 全双工模式

| 特性 | 普通模式 | 全双工模式 |
|------|----------|------------|
| **监听方式** | VAD 检测 | 持续监听 |
| **识别方式** | 说完触发 | 实时识别 |
| **打断支持** | ❌ 不支持 | ✅ 支持 |
| **自恢复** | ❌ 需要点击 | ✅ 自动 |
| **用户体验** | 半自动 | 全自动 |
| **适用场景** | 单次对话 | 持续交流 |

---

## 🎛️ 使用方式

### 启用全双工模式

1. 打开设置（齿轮图标⚙️）
2. 切换到 **VAD** 标签
3. 开启 **"全双工模式"** 开关
4. 重启应用

### 开始对话

1. **点击麦克风按钮** 🎤
2. **直接说话**（无需等待）
3. **AI 即时响应**
4. **随时打断**（说话即可打断）
5. **说完自动继续**（无需操作）

### 结束对话

1. **再次点击麦克风按钮** 🎤
2. 或直接关闭应用

---

## 🧪 测试方法

### 测试 1: 基本对话

**步骤：**
1. 启用全双工模式
2. 点击麦克风按钮
3. 说："你好"

**预期：**
- ✅ 实时显示"你好"
- ✅ AI 即时回复
- ✅ TTS 播放回复

---

### 测试 2: 打断功能

**步骤：**
1. 启用全双工模式
2. 点击麦克风按钮
3. 说："请给我讲一个故事"（长句）
4. AI 开始回答
5. 在 AI 说话时直接说："停"

**预期：**
- ✅ AI 立即停止
- ✅ 显示用户的"停"
- ✅ 处理新输入

---

### 测试 3: 连续对话

**步骤：**
1. 启用全双工模式
2. 点击麦克风按钮
3. 对话：
   - 你："你好"
   - AI："你好！"
   - 你："你是谁"
   - AI："我是AI助手..."
   - 你："再见"
   - AI："再见！"

**预期：**
- ✅ 每句话自动发送
- ✅ 每句话收到回复
- ✅ **全程无需重复点击** ✅

---

## 📝 日志分析

### 全双工模式启动

```
[Pipeline] 启动全双工流式模式...
[StreamingASR] Apple Speech 流式识别器已创建 (语言: zh-Hans)
[StreamingASR] Apple Speech 流式识别授权：authorized
[Pipeline] 麦克风采集已启动 (全双工模式)
[Pipeline] 麦克风采集已启动 (全双工模式)
[StreamingASR] 开始流式识别...
[StreamingASR] ASR 开始监听
[Pipeline] 全双工模式已启动，持续监听中...
```

### 用户说话

```
[StreamingASR] 识别结果: '你好' (isFinal: false)  // 实时部分结果
[StreamingASR] 识别结果: '你好，' (isFinal: false)  // 继续识别
[Pipeline] 全双工模式：检测到用户说话，打断 AI     // 实时打断
[StreamingASR] 识别结果: '你好，你是谁' (isFinal: true)  // 识别完成
[Pipeline] 全双工模式：用户说完 '你好，你是谁'
```

### AI 回复

```
[Pipeline] 处理全双工用户输入: '你好，你是谁'
[Pipeline] LLM 完成，共 20 tokens
[Pipeline] speakText: '我是 AI 助手...'
[TTS] 系统语音合成已就绪 (zh-CN)
```

### 继续监听

```
[Pipeline] 全双工模式：回复完成，继续监听
[StreamingASR] 识别完成，自动重启监听
[StreamingASR] 开始流式识别...
```

---

## 🐛 常见问题

### Q1: 全双工模式不工作

**检查：**
1. 设置中是否开启了"全双工模式"？
2. 应用是否重启？
3. 是否授权了语音识别和麦克风？

### Q2: 说话没有被识别

**检查：**
1. 是否在全双工模式下？
2. 麦克风权限是否授予？
3. 网络是否正常（Apple Speech 需要网络）？

### Q3: 打断不生效

**检查：**
1. 是否在全双工模式下？
2. 新说话是否足够大声？
3. 新说话是否被识别为独立语音？

### Q4: 自动恢复不工作

**检查：**
1. 是否在全双工模式下？
2. LLM 是否完成？
3. TTS 是否播放完成？

---

## 📂 相关文件

### 核心文件

- `StreamingASREngine.swift` - 流式语音识别引擎
- `DuplexVoicePipeline.swift` - 全双工管道（备用）
- `VoicePipeline.swift` - 主管道（已集成全双工）

### 辅助文件

- `AudioEngine.swift` - 音频采集
- `TTSEngine.swift` - 语音合成
- `LLMClient.swift` - LLM 调用
- `VADProcessor.swift` - 语音活动检测（普通模式用）

---

## 🔄 更新历史

### 2026-03-29

**新增功能：**
- ✅ 流式 ASR 引擎（`StreamingASREngine`）
- ✅ 全双工管道（`DuplexVoicePipeline`）
- ✅ VoicePipeline 全双工模式集成
- ✅ 实时识别
- ✅ 打断功能
- ✅ 自动恢复监听

**技术特点：**
- Apple Speech 实时识别
- 边说边识别，无需等待
- 说话即可打断
- 回复完成自动继续

---

## 🎯 总结

### 全双工流式交流的核心特点

1. **持续监听** - 不间断地监听麦克风
2. **实时识别** - 边说边识别，即时反馈
3. **流式输出** - LLM 逐字输出，实时响应
4. **打断支持** - 说话即可打断 AI
5. **自恢复** - 回复完成自动继续监听

### 使用体验

**之前：**
- ❌ 点击 → 说话 → 等待 → 说完触发 → 等待回复
- ❌ 需要手动操作每个步骤

**现在：**
- ✅ 点击一次 → 直接说话 → 即时响应 → 继续说话
- ✅ 类似真人对话，完全自动

---

**技术实现完成时间**: 2026-03-29  
**核心目标**: 实现类似真人的全双工流式语音交流体验
