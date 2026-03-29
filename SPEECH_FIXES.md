# ASR 语速和识别问题修复

## ✅ 已完成的修复

### 1. TTS 语速调整

**修改内容：**
- 默认语速从 `1.2` 调整为 `1.0`（正常语速）

**文件：** `MyAI/Models/AppState.swift:77`

```swift
// 修改前
@AppStorage("ttsSpeed") var ttsSpeed: Double = 1.2

// 修改后
@AppStorage("ttsSpeed") var ttsSpeed: Double = 1.0  // 正常语速
```

---

### 2. ASR 初始化优化

**修改内容：**
- 添加更详细的日志输出
- 添加 0.5 秒等待时间，确保 Apple Speech 授权完成

**文件：** `MyAI/Pipeline/VoicePipeline.swift:246-249`

```swift
print("[Pipeline] ASR: Apple Speech，语言=\(config.asrLanguage)")
asr.initializeAppleSpeech(language: config.asrLanguage)
// 等待授权完成
try? await Task.sleep(nanoseconds: 500_000_000) // 0.5 秒
print("[Pipeline] ASR Apple Speech 初始化完成")
```

---

## 🔍 ASR 问题诊断

### 可能的原因

1. **Apple Speech 未授权**
   - 系统需要用户授权才能使用语音识别
   - 授权弹窗可能被忽略或拒绝

2. **语言设置错误**
   - 语言标识不正确
   - 当前语言不可用

3. **初始化未完成就开始识别**
   - 授权需要时间
   - 应用启动立即说话可能失败

---

## 🛠️ 解决方法

### 方法 1: 检查系统授权（最重要）

1. 打开 **系统设置** → **隐私与安全** → **语音识别**
2. 找到 **MyAI** 应用
3. 确保开关已打开（绿色）

如果 MyAI 不在列表中：
- 首次使用语音识别时会自动弹出授权请求
- 点击"好"或"允许"

---

### 方法 2: 检查语言设置

1. 打开 MyAI 设置（点击齿轮图标⚙️）
2. 切换到 **ASR** 标签
3. 查看语言设置

**推荐设置：**
- 中文普通话：`zh-Hans`
- 中文繁体：`zh-Hant`
- 英语：`en-US`
- 日语：`ja-JP`

---

### 方法 3: 等待初始化完成

应用启动后：
1. 等待 1-2 秒
2. 看到状态显示"就绪"或"全双工对话中"
3. 再开始说话

**不要：**
- ❌ 应用一打开就立即说话
- ❌ 在授权弹窗前说话

---

## 📊 验证测试

### 测试步骤

1. **重启应用**
   ```bash
   # 退出应用
   Cmd + Q
   
   # 重新打开 MyAI
   ```

2. **查看启动日志**（在 Xcode 控制台）

**正常日志：**
```
[Pipeline] ASR: Apple Speech，语言=zh-Hans
[ASR] Apple Speech 已就绪 (zh-Hans)
[ASR] Apple Speech 授权：authorized
[Pipeline] ASR Apple Speech 初始化完成
```

**异常日志：**
```
[ASR] Apple Speech 不可用
[ASR] Apple Speech 授权：denied  // 未授权
[ASR] Apple Speech 授权：notDetermined  // 未决定
```

3. **测试语音识别**
   - 点击麦克风按钮
   - 说话："你好，测试语音识别"
   - 查看是否显示文字

**预期结果：**
- ✅ 立即显示："你好，测试语音识别"
- ✅ 响应时间 <1 秒

**失败情况：**
- ❌ 显示"[语音 1.5 秒]"：ASR 未工作
- ❌ 无任何反应：授权问题
- ❌ 显示乱码：语言设置错误

---

## ⚙️ 手动调整语速

如果觉得语速不合适，可以在设置中调整：

1. 打开设置（点击齿轮图标⚙️）
2. 切换到 **TTS** 标签
3. 调整 **语速** 滑块

**推荐值：**
- 快速：`1.2` - `1.5`
- 正常：`1.0`（当前设置）
- 慢速：`0.7` - `0.9`

---

## 📝 完整配置

### 当前默认配置（最小最快）

| 组件 | 后端 | 语言/参数 | 说明 |
|------|------|-----------|------|
| **ASR** | Apple Speech | zh-Hans | 系统自带，快速 |
| **TTS** | 系统语音 | zh-CN, 1.0 | 系统自带，正常语速 |
| **LLM** | oMLX | Qwen3.5-4B | 本地运行 |

### 如果需要更高质量

| 组件 | 后端 | 语言/参数 | 说明 |
|------|------|-----------|------|
| **ASR** | MLX Audio | Qwen3-ASR-1.7B | 识别更准确 |
| **TTS** | MLX Audio | Qwen3-TTS-0.6B | 语音更自然 |
| **LLM** | oMLX | Qwen3.5-4B | 本地运行 |

---

## 🐛 常见问题

### Q1: 说话后显示"[语音 X 秒]"

**A:** ASR 未正确识别

**解决方法：**
1. 检查系统授权（最重要）
2. 确认语言设置正确
3. 重启应用

---

### Q2: 完全没有任何反应

**A:** 可能是麦克风或授权问题

**解决方法：**
1. 系统设置 → 隐私与安全 → 麦克风 → 检查 MyAI
2. 系统设置 → 隐私与安全 → 语音识别 → 检查 MyAI
3. 重启应用

---

### Q3: 语速太快/太慢

**A:** 调整 TTS 语速设置

**解决方法：**
1. 打开设置 → TTS
2. 调整语速滑块
3. 测试效果

---

### Q4: 识别结果不准确

**A:** 可能是语言设置或环境问题

**解决方法：**
1. 确认语言设置正确（中文用 zh-Hans）
2. 在安静环境测试
3. 说话清晰缓慢
4. 尝试切换到 MLX ASR（如果可用）

---

## 📈 性能监控

### 查看 ASR 性能

启动应用后在 Xcode 查看日志：

**正常性能：**
```
[ASR] Apple Speech 开始识别 (1.5 秒)...
[ASR] Apple Speech 结果：'你好测试'
```

**响应时间：**
- Apple Speech: <0.5 秒
- MLX ASR: 1-2 秒

---

## 📚 相关文档

- [MINIMAL_MODEL_CONFIG.md](MINIMAL_MODEL_CONFIG.md) - 最小模型配置
- [ASR_TTS_FIX.md](ASR_TTS_FIX.md) - ASR 和 TTS 问题修复
- [MEMORY_OPTIMIZATION.md](MEMORY_OPTIMIZATION.md) - 内存优化

---

**修复完成时间**: 2026-03-29  
**修改内容**: 
- TTS 语速：1.2 → 1.0
- ASR 初始化：添加等待和详细日志
