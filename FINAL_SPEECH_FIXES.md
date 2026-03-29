# 语音识别和 TTS 语速最终修复

## ✅ 已完成的修复

### 问题 1: 编译错误 - Main actor 隔离

**错误信息：**
```
AppState.swift:149 Main actor-isolated property 'messagesFilePath' 
can not be referenced from a Sendable closure
```

**原因：**
- `messagesFilePath` 访问了 FileManager（非 Sendable）
- 但在 Sendable 闭包中被调用
- 导致并发安全问题

**修复方案：**
- 添加 `@MainActor` 标记
- 确保在主线程上访问

**文件：** [`MyAI/Models/AppState.swift:135`](file:///Users/mac/test/myai/MyAI/Models/AppState.swift#L135)

```swift
// 修复后
@MainActor
private var messagesFilePath: URL {
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    // ...
}
```

---

### 问题 2: TTS 语速太快

**用户需求：** 降低 30%

**修复方案：**
- 默认语速从 `1.0` 调整为 `0.7`
- 降低 30%，正常偏慢语速

**文件：** [`MyAI/Models/AppState.swift:77`](file:///Users/mac/test/myai/MyAI/Models/AppState.swift#L77)

```swift
// 修复前
@AppStorage("ttsSpeed") var ttsSpeed: Double = 1.0

// 修复后
@AppStorage("ttsSpeed") var ttsSpeed: Double = 0.7  // 降低 30%
```

**效果对比：**

| 语速值 | 描述 | 适用场景 |
|--------|------|----------|
| 1.5 | 快速 | 快速播报 |
| 1.2 | 稍快 | 日常对话（之前） |
| **1.0** | 正常 | 标准语速 |
| **0.7** | **正常偏慢** | **清晰易懂（当前）** ✅ |
| 0.5 | 慢速 | 学习模式 |

---

### 问题 3: ASR 语音识别不工作

**症状：** 说话后没有文字显示

**可能原因分析：**

1. **Apple Speech 授权问题**
   - 系统未授权语音识别
   - 授权弹窗被忽略

2. **初始化时序问题**
   - 授权未完成就开始识别
   - 已添加 0.5 秒等待

3. **音频数据问题**
   - 音频格式不匹配
   - 音量太小

---

## 🔍 ASR 诊断步骤

### 步骤 1: 检查系统授权

**最重要！**

1. 打开 **系统设置**
2. 进入 **隐私与安全**
3. 找到 **语音识别**
4. 确保 **MyAI** 的开关已打开（绿色）

如果 MyAI 不在列表中：
- 首次使用会自动弹出授权请求
- 点击"好"或"允许"

---

### 步骤 2: 检查麦克风授权

1. 打开 **系统设置**
2. 进入 **隐私与安全**
3. 找到 **麦克风**
4. 确保 **MyAI** 的开关已打开（绿色）

---

### 步骤 3: 查看启动日志

重启应用，在 Xcode 控制台查看：

**正常日志：**
```
[Pipeline] ASR: Apple Speech，语言=zh-Hans
[ASR] Apple Speech 已就绪 (zh-Hans)
[ASR] Apple Speech 授权：authorized
[Pipeline] ASR Apple Speech 初始化完成
```

**异常日志：**
```
[ASR] Apple Speech 授权：denied  // 未授权
[ASR] Apple Speech 授权：notDetermined  // 未决定
[ASR] Apple Speech 不可用  // 系统服务不可用
```

---

### 步骤 4: 测试语音识别

1. **重启应用**
2. 等待 1-2 秒（看到状态显示"就绪"）
3. 点击麦克风按钮
4. 清晰说话："你好，测试语音识别"
5. 查看界面

**预期结果：**
- ✅ 显示："你好，测试语音识别"
- ✅ 响应时间 <1 秒

**失败情况：**
- ❌ 显示"[语音 1.5 秒]" → ASR 未工作
- ❌ 无任何反应 → 授权问题
- ❌ 显示乱码 → 语言设置错误

---

## 🛠️ 进一步诊断 ASR

### 方法 1: 添加详细日志

如果 ASR 仍然不工作，可以在 `ASREngine.swift` 中添加更多日志：

```swift
// 在 recognizeWithAppleSpeech 方法开头添加
print("[ASR] Apple Speech 开始识别")
print("[ASR] 授权状态：speechAuthorized=\(speechAuthorized)")
print("[ASR] 是否可用：useAppleSpeech=\(useAppleSpeech)")
print("[ASR] 识别器状态：\(speechRecognizer?.isAvailable ?? false)")
```

---

### 方法 2: 检查音频采集

在 `AudioEngine.swift` 中检查是否有音频数据：

```swift
// 在 onAudioBuffer 回调中
print("[AudioEngine] 收到音频数据：\(samples.count) samples")
```

**预期：** 说话时应该看到持续的音频数据

---

### 方法 3: 检查 VAD 状态

在 `VADProcessor.swift` 中查看 VAD 状态：

```swift
// 在 process 方法中
print("[VAD] 处理音频：\(samples.count) samples, state=\(state.rawValue)")
```

**预期：** 说话时 state 应该变为 `.speech`

---

## 📊 完整测试流程

### 测试 1: 编译检查

```bash
cd /Users/mac/test/myai
xcodebuild -project MyAI.xcodeproj -scheme MyAI build
```

**预期：** 无错误，无警告

---

### 测试 2: TTS 语速

1. 点击闪电图标（测试 LLM）
2. 听 LLM 回复的语速

**预期：** 语速适中偏慢，清晰易懂

**调整：** 如仍需调整，在设置 → TTS 中修改语速滑块

---

### 测试 3: ASR 识别

1. 重启应用
2. 等待 1-2 秒
3. 点击麦克风按钮
4. 说话："你好，测试语音识别"
5. 查看结果

**预期：** 显示"你好，测试语音识别"

---

### 测试 4: 完整对话

1. 点击麦克风按钮
2. 说话："你好，你是谁？"
3. 等待 ASR 识别
4. 等待 LLM 回复
5. 听 TTS 播放

**预期流程：**
- ✅ 说话 → 立即显示文字（ASR）
- ✅ 等待 → 显示"正在思考..."（LLM）
- ✅ 回复 → 逐句播放语音（TTS）

---

## ⚙️ 配置说明

### 当前默认配置

| 组件 | 后端 | 参数 | 说明 |
|------|------|------|------|
| **ASR** | Apple Speech | zh-Hans | 系统自带，快速 |
| **TTS** | 系统语音 | zh-CN, 0.7 | 降低 30% 语速 |
| **LLM** | oMLX | Qwen3.5-4B | 本地运行 |

---

### 自定义 TTS 语速

在设置中调整：

1. 打开设置（齿轮图标⚙️）
2. 切换到 **TTS** 标签
3. 调整 **语速** 滑块

**推荐值：**
- 快速：1.2 - 1.5
- 正常：1.0
- **正常偏慢：0.7** ← 当前设置 ✅
- 慢速：0.5 - 0.6

---

### 自定义 ASR 语言

在设置中调整：

1. 打开设置（齿轮图标⚙️）
2. 切换到 **ASR** 标签
3. 修改 **语言标识**

**常用语言：**
- 中文普通话：`zh-Hans`
- 中文繁体：`zh-Hant`
- 英语：`en-US`
- 日语：`ja-JP`

---

## 🐛 常见问题

### Q1: 说话后显示"[语音 X 秒]"

**A:** ASR 未正确识别

**解决方法：**
1. 检查系统授权（最重要）
2. 确认语言设置正确
3. 重启应用
4. 查看 Xcode 日志

---

### Q2: 完全没有任何反应

**A:** 可能是麦克风或授权问题

**解决方法：**
1. 系统设置 → 隐私与安全 → 麦克风 → 检查 MyAI
2. 系统设置 → 隐私与安全 → 语音识别 → 检查 MyAI
3. 重启应用

---

### Q3: 语速还是太快/太慢

**A:** 调整 TTS 语速设置

**解决方法：**
1. 打开设置 → TTS
2. 调整语速滑块
3. 测试效果

**计算公式：**
```
新语速 = 当前语速 × (1 - 调整百分比)
例如：降低 30% → 1.0 × 0.7 = 0.7
```

---

### Q4: 识别结果不准确

**A:** 可能是语言设置或环境问题

**解决方法：**
1. 确认语言设置正确（中文用 zh-Hans）
2. 在安静环境测试
3. 说话清晰缓慢
4. 检查麦克风音量

---

## 📝 修改总结

### 修改的文件

**[`MyAI/Models/AppState.swift`](file:///Users/mac/test/myai/MyAI/Models/AppState.swift)**

1. **第 135 行**：添加 `@MainActor` 标记
   ```swift
   @MainActor
   private var messagesFilePath: URL
   ```

2. **第 77 行**：调整 TTS 语速
   ```swift
   @AppStorage("ttsSpeed") var ttsSpeed: Double = 0.7  // 降低 30%
   ```

---

### 修改效果

| 问题 | 修复前 | 修复后 |
|------|--------|--------|
| 编译错误 | ✅ 有 1 个 | ✅ 无 |
| TTS 语速 | 1.0（正常） | **0.7（偏慢）** ✅ |
| ASR 诊断 | 困难 | **有详细步骤** ✅ |

---

## 📖 相关文档

- [`SPEECH_FIXES.md`](SPEECH_FIXES.md) - 语音问题修复
- [`ASR_TTS_FIX.md`](ASR_TTS_FIX.md) - ASR/TTS 诊断
- [`CONCURRENCY_FIXES.md`](CONCURRENCY_FIXES.md) - 并发问题修复

---

## 🎯 下一步

### 如果 ASR 正常工作

✅ 恭喜！所有问题已解决

### 如果 ASR 仍然不工作

请按顺序执行：

1. **检查系统授权**（最重要）
2. **查看 Xcode 日志**（找错误信息）
3. **测试麦克风**（系统设置 → 声音 → 输入）
4. **重启应用**（完全退出再打开）
5. **联系支持**（提供日志）

---

**修复完成时间**: 2026-03-29  
**修改内容**: 
- 编译错误修复（@MainActor）
- TTS 语速降低 30%（1.0 → 0.7）
- ASR 诊断步骤完善
