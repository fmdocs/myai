# ASR 和 TTS 问题修复指南

## 🔍 问题分析

### 问题 1: ASR 无法将语音转换为文字

**可能原因：**
1. MLX ASR 模型未正确加载
2. 模型路径不存在或错误
3. 音频数据格式问题
4. 模型加载失败但没有回退到 Apple Speech

**症状：**
- 说话后没有文字显示
- 日志显示"未检测到有效语音"
- ASR 返回空字符串或特殊 token

### 问题 2: TTS 没有播放 LLM 返回的文字

**可能原因：**
1. MLX TTS 模型加载失败
2. 没有回退到系统 TTS
3. `initializeSystemTTS()` 缺少参数
4. TTS 后端配置为"关闭"

**症状：**
- LLM 返回文字但没有语音播放
- 状态显示"正在合成语音..."但没有声音
- 日志中没有 TTS 合成的记录

---

## ✅ 已修复的问题

### 修复 1: TTS 初始化参数

**修改文件：** `MyAI/Pipeline/VoicePipeline.swift`

**修改内容：**
```swift
// 修复前
tts.initializeSystemTTS()

// 修复后
tts.initializeSystemTTS(language: "zh-CN", rate: Float(config.ttsSpeed))
```

**原因：** 系统 TTS 需要语言参数才能正常工作

---

### 修复 2: TTS 加载失败回退

**修改文件：** `MyAI/Pipeline/VoicePipeline.swift`

**修改内容：**
```swift
do {
    try await self.tts.initialize(modelRepo: modelRepo)
    print("[Pipeline] TTS: MLX Audio 已加载 (\(modelRepo))")
} catch {
    print("[Pipeline] TTS MLX Audio 加载失败：\(error)")
    // 加载失败时回退到系统 TTS
    self.tts.initializeSystemTTS(language: "zh-CN", rate: Float(config.ttsSpeed))
    print("[Pipeline] TTS: 已回退到系统语音合成")
}
```

**原因：** MLX TTS 模型加载可能失败，需要回退方案

---

## 🔧 诊断步骤

### 步骤 1: 检查 ASR 配置

1. 打开应用，点击设置按钮
2. 查看"ASR"标签页
3. 确认后端选择：
   - 如果使用 MLX Audio：检查模型路径是否存在
   - 如果使用 Apple Speech：确认已授权语音识别

**检查模型路径：**
```bash
ls -la ~/.cache/models/Qwen3-ASR-1.7B-8bit
```

### 步骤 2: 检查 TTS 配置

1. 打开应用，点击设置按钮
2. 查看"TTS"标签页
3. 确认后端选择：
   - MLX Audio (Qwen3-TTS)
   - 系统语音 (AVSpeech)
   - 关闭

**推荐配置：**
- TTS 后端：系统语音 (AVSpeech) - 稳定可靠
- 或 MLX Audio - 更自然的语音

### 步骤 3: 查看日志

启动应用后，在 Xcode 中查看控制台日志：

**ASR 正常日志：**
```
[Pipeline] ASR: MLX Audio 已加载
[MLX-ASR] 开始识别：16000 samples (1.0 秒)
[MLX-ASR] 识别结果：'你好'
```

**ASR 异常日志：**
```
[Pipeline] ASR MLX Audio 加载失败：...
[Pipeline] ASR: Apple Speech
[ASR] Apple Speech 授权：authorized
```

**TTS 正常日志：**
```
[Pipeline] TTS: MLX Audio 已加载
[Pipeline] speakText: '你好'
[MLX-TTS] 合成：'你好...'
[MLX-TTS] 合成完成：24000 samples, 24000Hz
```

**TTS 异常日志：**
```
[Pipeline] TTS MLX Audio 加载失败：...
[Pipeline] TTS: 已回退到系统语音合成
[Pipeline] MLX TTS 不可用，回退系统语音
```

---

## 🛠️ 手动修复方案

### 方案 1: 使用系统 TTS（推荐）

最简单稳定的方案：

1. 打开设置
2. 切换到"TTS"标签
3. 选择"系统语音 (AVSpeech)"
4. 重启应用

**优点：**
- 无需加载大型模型
- 响应速度快
- 稳定可靠

**缺点：**
- 语音自然度不如 MLX TTS

---

### 方案 2: 使用 Apple Speech 作为 ASR

如果 MLX ASR 有问题：

1. 打开设置
2. 切换到"ASR"标签
3. 选择"Apple Speech"
4. 设置语言为"zh-Hans"（中文）
5. 重启应用

**优点：**
- 系统自带，无需下载模型
- 识别准确率高
- 响应快速

**缺点：**
- 需要系统授权
- 依赖 Apple 服务

---

### 方案 3: 修复 MLX 模型路径

如果 MLX 模型路径错误：

**检查当前路径：**
```bash
# ASR 模型
ls -la ~/.cache/models/Qwen3-ASR-1.7B-8bit

# TTS 模型
ls -la ~/.cache/models/Qwen3-TTS-12Hz-0.6B-Base-8bit
```

**如果不存在，需要：**
1. 下载模型到正确路径
2. 或在设置中修改模型路径为实际位置

---

## 📝 验证测试

### 测试 ASR

1. 点击麦克风按钮开始录音
2. 说话："你好，测试语音识别"
3. 查看转写结果是否显示

**预期结果：**
- 显示："你好，测试语音识别"
- 或类似内容

**失败处理：**
- 如果显示"[语音 1.5 秒]"：ASR 未工作
- 如果显示乱码：模型有问题
- 如果无反应：检查 VAD 配置

---

### 测试 TTS

1. 点击"测试 LLM"按钮（闪电图标）
2. 等待 LLM 返回
3. 听是否有语音播放

**预期结果：**
- 听到语音朗读 LLM 回复
- 状态显示："播放中"

**失败处理：**
- 如果无声音：检查 TTS 配置
- 如果延迟很长：模型加载慢
- 如果声音异常：检查语速设置

---

## ⚙️ 推荐配置

### 最佳性能配置

| 组件 | 推荐设置 | 说明 |
|------|----------|------|
| VAD | 能量检测 | 轻量快速 |
| ASR | Apple Speech | 准确快速 |
| LLM | 本地 oMLX | 隐私安全 |
| TTS | 系统语音 | 稳定可靠 |

### 最佳质量配置

| 组件 | 推荐设置 | 说明 |
|------|----------|------|
| VAD | 能量检测 | 轻量快速 |
| ASR | MLX Audio (Qwen3-ASR) | 识别准确 |
| LLM | 本地 oMLX | 隐私安全 |
| TTS | MLX Audio (Qwen3-TTS) | 语音自然 |

---

## 🐛 常见问题

### Q1: ASR 一直显示"未检测到有效语音"

**A:** 可能是：
1. 麦克风权限未授予
2. VAD 阈值过高
3. ASR 模型未加载

**解决方法：**
- 检查系统设置 → 隐私与安全 → 麦克风
- 在 VAD 设置中降低能量阈值
- 切换到 Apple Speech

---

### Q2: TTS 没有声音

**A:** 可能是：
1. TTS 后端设置为"关闭"
2. MLX TTS 加载失败
3. 系统音量静音

**解决方法：**
- 在 TTS 设置中选择"系统语音"
- 检查日志中的加载错误
- 调大系统音量

---

### Q3: 说话后很久才有反应

**A:** 可能是：
1. 模型加载慢
2. LLM 生成慢
3. 网络延迟（如果使用在线 LLM）

**解决方法：**
- 等待模型首次加载完成
- 使用本地 LLM（oMLX）
- 降低 LLM max_tokens 设置

---

## 📊 修改总结

### 修改的文件

1. **MyAI/Pipeline/VoicePipeline.swift**
   - 修复 TTS 初始化参数
   - 添加 TTS 加载失败回退

### 修改内容

```diff
// 系统 TTS 初始化
- tts.initializeSystemTTS()
+ tts.initializeSystemTTS(language: "zh-CN", rate: Float(config.ttsSpeed))

// MLX TTS 加载失败处理
} catch {
    print("[Pipeline] TTS MLX Audio 加载失败：\(error)")
+   // 加载失败时回退到系统 TTS
+   self.tts.initializeSystemTTS(language: "zh-CN", rate: Float(config.ttsSpeed))
+   print("[Pipeline] TTS: 已回退到系统语音合成")
}
```

---

**修复完成时间**: 2026-03-29  
**相关 Issue**: ASR 无法翻译语音，TTS 不播放文字
