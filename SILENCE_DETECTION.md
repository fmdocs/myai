# 静音检测功能说明

## ✅ 已实现的功能

### 问题描述
**之前的问题：** 用户讲话后，识别结果一直堆在那里，没有自动发送给 LLM

**原因：** Apple Speech 的 `isFinal` 是等服务认为语音处理完毕才返回，这个时间很长

**解决方案：** 添加**静音检测**来判断用户什么时候"讲完了"

---

## 🔧 技术实现

### 静音检测逻辑

```
用户说话 → 实时识别 → 等待静音 1.5 秒 → 判定讲完 → 发送给 LLM
            ↓
      实时显示文字
```

### 核心参数

| 参数 | 值 | 说明 |
|------|-----|------|
| `silenceTimeout` | 1.5 秒 | 1.5 秒静音认为讲完 |
| 检测间隔 | 0.5 秒 | 每 0.5 秒检查一次 |

### 工作流程

#### 1. 开始监听时
```swift
lastSpeechTime = Date()           // 重置最后说话时间
lastRecognizedText = ""           // 重置识别文本
startSilenceDetection()            // 开始静音检测计时器
```

#### 2. 收到实时识别结果时
```swift
if !text.isEmpty && text != lastRecognizedText {
    lastSpeechTime = Date()       // 更新最后说话时间
    lastRecognizedText = text     // 更新识别文本
}
```

#### 3. 静音检测计时器
```swift
每 0.5 秒检查一次：
if 当前时间 - lastSpeechTime >= 1.5 秒 {
    // 判定用户讲完了
    onSpeechCompleted?(lastRecognizedText)
}
```

#### 4. 讲完判定后
```swift
onSpeechCompleted?(completedText)  // 触发回调
lastSpeechTime = Date()           // 重置，准备下一次
lastRecognizedText = ""           // 重置，准备下一次
```

---

## 📝 代码修改

### StreamingASREngine.swift

#### 新增属性
```swift
var onSpeechCompleted: ((String) -> Void)?  // 用户讲完回调

private var lastSpeechTime: Date = Date()
private var lastRecognizedText: String = ""
private var silenceCheckTimer: Timer?
private let silenceTimeout: TimeInterval = 1.5
```

#### 新增方法
```swift
startSilenceDetection()  // 开始静音检测
stopSilenceDetection()   // 停止静音检测
checkSilence()          // 检查是否静音超时
```

#### 修改方法
```swift
startListening()        // 添加静音检测逻辑
stopListening()         // 添加停止静音检测
restartListening()      // 改为 public，自动重启
```

---

## 🎯 使用方式

### 正常工作流程

```
1. 用户点击麦克风
   ↓
2. 开始流式识别 + 静音检测
   ↓
3. 用户说话："你好"
   ↓
4. 实时显示："你好"
   ↓
5. 用户停止说话
   ↓
6. 等待 1.5 秒静音
   ↓
7. 判定讲完，发送给 LLM
   ↓
8. AI 回复，播放 TTS
   ↓
9. 继续监听（等待下一句话）
```

### 用户体验

- ✅ **边说边显示**：说话时实时显示识别文字
- ✅ **说完即发**：停止说话 1.5 秒后自动发送
- ✅ **无需操作**：不需要点击按钮或其他操作
- ✅ **持续对话**：AI 回复完成后自动继续监听

---

## ⚙️ 参数调整

### 如果觉得 1.5 秒太长

**修改位置：** `StreamingASREngine.swift:32`

```swift
private let silenceTimeout: TimeInterval = 1.5  // 改为 1.0
```

**效果：** 停止说话后 1.0 秒就发送

---

### 如果觉得 1.5 秒太短

**修改位置：** `StreamingASREngine.swift:32`

```swift
private let silenceTimeout: TimeInterval = 2.0  // 改为 2.0
```

**效果：** 停止说话后 2.0 秒才发送，更稳健

---

## 📊 场景示例

### 场景 1: 短句
```
用户说："你好" (0.5 秒)
→ 1.5 秒后自动发送
→ AI 回复
```

### 场景 2: 长句
```
用户说："请给我讲一个关于机器人的故事" (3 秒)
→ 1.5 秒后自动发送
→ AI 回复
```

### 场景 3: 中间停顿
```
用户说："请给我讲一个" (1 秒)
用户停顿 (0.8 秒)
用户继续："关于机器人的故事" (1.5 秒)
→ 1.5 秒后自动发送（合并为一句）
→ AI 回复
```

### 场景 4: 连续快速说话
```
用户说："你好" (0.3 秒)
用户说："你是谁" (0.5 秒)
→ 1.5 秒后自动发送（合并）
→ AI 回复
```

---

## 🐛 常见问题

### Q1: 说话停顿时被误判发送

**A:** 增加静音超时时间

```swift
silenceTimeout: 2.0  // 从 1.5 改为 2.0
```

---

### Q2: 说完后等太久才发送

**A:** 减少静音超时时间

```swift
silenceTimeout: 1.0  // 从 1.5 改为 1.0
```

---

### Q3: 静音检测不工作

**检查：**
1. Timer 是否在主线程运行
2. `lastSpeechTime` 是否正确更新
3. 是否有多个识别任务同时运行

---

## 📝 日志分析

### 正常日志

```
[StreamingASR] 开始流式识别...
[StreamingASR] 识别结果: '你' (isFinal: false)
[StreamingASR] 识别结果: '你好' (isFinal: false)
[StreamingASR] 识别结果: '你好，' (isFinal: false)
[StreamingASR] 静音超时 (1.5秒)，判定用户讲完
[Pipeline] 全双工模式：用户讲完 '你好，'
[Pipeline] 处理全双工用户输入: '你好，'
```

### 关键日志

- `[StreamingASR] 识别结果: ...` - 实时识别
- `[StreamingASR] 静音超时 (1.5秒)，判定用户讲完` - 判定讲完
- `[Pipeline] 全双工模式：用户讲完 ...` - 触发处理

---

## 🔄 更新历史

### 2026-03-29

**新增功能：**
- ✅ 静音检测计时器
- ✅ `onSpeechCompleted` 回调
- ✅ 基于静音的"讲完"判定
- ✅ 自动发送给 LLM

**技术细节：**
- Timer 每 0.5 秒检查一次
- 1.5 秒静音判定讲完
- 合并连续说话为一句

---

## 🎯 总结

### 实现的功能

1. ✅ **静音检测**：1.5 秒静音判定讲完
2. ✅ **实时显示**：边说边显示识别文字
3. ✅ **自动发送**：讲完后自动发送给 LLM
4. ✅ **持续对话**：AI 回复后自动继续监听

### 用户体验

**之前：**
- ❌ 识别结果堆在那里
- ❌ 需要等很久或手动操作

**现在：**
- ✅ 边说边显示
- ✅ 说完 1.5 秒自动发送
- ✅ 无需任何操作
- ✅ 真正的全双工流式交流

---

**功能实现时间**: 2026-03-29  
**核心目标**: 自动判断用户讲话结束，无需手动操作
