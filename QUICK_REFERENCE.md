# MyAI 优化快速参考

## 🎯 核心优化点

### 1. 缓冲区优化
```
VAD: 10 秒 → 3 秒 (减少 70%)
AudioEngine: 2048 → 1024 (减少 50%)
```

### 2. 日志频率优化
```
VAD 检查：每 20 次 → 每 100 次
VAD 处理：每 100 次 → 每 200 次
AudioEngine: 每 50 次 → 每 200 次
```

### 3. TTS 缓存
```
最大缓存：50 句
命中速度：<0.1 秒 (提升 20-50 倍)
```

### 4. 内存监控
```
检查间隔：30 秒
状态打印：60 秒
警告阈值：80%
临界阈值：90%
```

---

## 🔧 关键参数位置

### VAD 缓冲区
```swift
// MyAI/Audio/VADProcessor.swift:45
self.maxRingBufferSamples = config.sampleRate * 3  // 3 秒
```

### AudioEngine 缓冲区
```swift
// MyAI/Audio/AudioEngine.swift:8
private let bufferSize: AVAudioFrameCount = 1024
```

### TTS 缓存大小
```swift
// MyAI/Speech/TTSEngine.swift:14
private let maxCacheSize = 50
```

### 日志频率
```swift
// MyAI/Audio/VADProcessor.swift:87
if Int(now.timeIntervalSince1970 * 2) % 100 == 0 { ... }

// MyAI/Audio/VADProcessor.swift:121
if logCounter % 200 == 0 { ... }

// MyAI/Audio/AudioEngine.swift:64
if self.logRawCounter % 200 == 1 { ... }
```

### 内存监控
```swift
// MyAI/Utils/MemoryManager.swift:11-12
private let warningThreshold: Double = 0.8
private let criticalThreshold: Double = 0.9

// MyAI/Utils/MemoryManager.swift:97
let interval: TimeInterval = 30.0
```

---

## 📊 预期效果

### 内存使用
- VAD 缓冲：~640KB → ~192KB
- AudioEngine: ~32KB → ~16KB
- TTS 重复：0MB（缓存命中）

### 响应时间
- TTS 重复：2-5 秒 → <0.1 秒
- 音频延迟：~128ms → ~64ms

---

## 🧪 验证命令

```bash
# 1. 验证 VAD 缓冲区
grep "sampleRate \* 3" MyAI/Audio/VADProcessor.swift

# 2. 验证 AudioEngine 缓冲区
grep "bufferSize.*1024" MyAI/Audio/AudioEngine.swift

# 3. 验证 MemoryManager
grep "MemoryManager" MyAI/Pipeline/VoicePipeline.swift

# 4. 验证 TTS 缓存
grep "ttsCache" MyAI/Speech/TTSEngine.swift

# 5. 查看内存使用
ps aux | grep -E "MyAI|oMLX"
```

---

## 📝 日志示例

### 内存状态（每 60 秒）
```
[MemoryManager] 内存使用：256.3MB / 16384.0MB (1.6%)
```

### TTS 缓存命中
```
[TTS] 缓存命中：'你好...'
```

### TTS 缓存保存
```
[TTS] 缓存已保存，当前缓存数：1
```

### 内存警告
```
[MemoryManager] ⚠️ 收到系统内存警告
[Pipeline] 收到系统内存警告，释放资源...
[TTS] 缓存已清空
```

---

## ⚙️ 调整建议

### 更激进优化
```swift
// VAD 缓冲区：3 秒 → 2 秒
self.maxRingBufferSamples = config.sampleRate * 2

// TTS 缓存：50 句 → 100 句
private let maxCacheSize = 100

// 内存警告：80% → 70%
private let warningThreshold: Double = 0.7
```

### 更详细日志
```swift
// VAD 检查：100 次 → 50 次
if Int(now.timeIntervalSince1970 * 2) % 50 == 0 { ... }

// AudioEngine: 200 次 → 50 次
if self.logRawCounter % 50 == 1 { ... }
```

---

## 📚 相关文档

- [详细优化说明](MEMORY_OPTIMIZATION.md)
- [验证清单](OPTIMIZATION_CHECKLIST.md)
- [总结报告](OPTIMIZATION_SUMMARY.md)

---

**最后更新**: 2026-03-29
