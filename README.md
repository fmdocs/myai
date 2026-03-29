# MyAI — 全本地 AI 语音助手

macOS 菜单栏原生应用。全离线语音对话：说话 → 识别 → AI 思考 → 语音回答。

## 技术栈

| 组件 | 技术 | 说明 |
|------|------|------|
| VAD | Silero VAD (sherpa-onnx) | 只识别人声，过滤背景噪音 |
| ASR | SenseVoice CTC (sherpa-onnx) | 中文语音识别 |
| LLM | Qwen3.5-4b (omlx/Ollama) | 本地大模型，兼容 OpenAI API |
| TTS | MeloTTS (sherpa-onnx) | 中文语音合成 |
| 框架 | Swift + SwiftUI + AVFoundation | macOS 原生 |

## 快速开始

```bash
# 1. 环境搭建（编译 sherpa-onnx + 下载模型）
chmod +x scripts/setup.sh
./scripts/setup.sh

# 2. 生成 Xcode 项目
brew install xcodegen
xcodegen generate

# 3. 用 Xcode 打开并运行
open MyAI.xcodeproj
```

## 项目结构

```
MyAI/
├── MyAIApp.swift              # App 入口，菜单栏设置
├── Views/
│   ├── PopoverView.swift      # 主浮窗 UI（对话 + 状态）
│   ├── ChatBubbleView.swift   # 对话气泡
│   └── SettingsView.swift     # 设置面板
├── Audio/
│   ├── AudioEngine.swift      # AVAudioEngine 封装（录音 + 播放）
│   └── VADProcessor.swift     # Silero VAD 语音检测
├── Speech/
│   ├── ASREngine.swift        # 语音识别引擎
│   └── TTSEngine.swift        # 语音合成引擎
├── LLM/
│   ├── LLMClient.swift        # OpenAI/Ollama 兼容 REST 客户端
│   └── ConversationManager.swift  # 对话历史管理
├── Pipeline/
│   └── VoicePipeline.swift    # 全流程编排：VAD→ASR→LLM→TTS
├── Models/
│   ├── AppState.swift         # 全局状态
│   └── ChatMessage.swift      # 消息数据模型
├── Bridging/
│   ├── SherpaOnnx-Bridging-Header.h
│   └── SherpaOnnxWrapper.swift    # sherpa-onnx C API 封装
└── Info.plist
```

## 数据流

```
麦克风 → AVAudioEngine (16kHz mono)
  → Silero VAD (30ms chunks)
  → SenseVoice ASR → 文本
  → LLM API (stream) → 逐 token 生成
  → MeloTTS → 逐句合成音频
  → AVAudioEngine 播放
  → 检测到新语音时自动打断
```

## 模型文件

模型存放在 `~/Library/Application Support/MyAI/models/`：

```
models/
├── vad/silero_vad.onnx          # ~2MB
├── asr/model.onnx + tokens.txt  # ~200MB (SenseVoice)
└── tts/model.onnx + tokens.txt  # ~100MB (MeloTTS)
```

运行 `./scripts/setup.sh` 自动下载 VAD 模型，ASR/TTS 模型需手动下载（脚本会给出链接）。

## 配置

在应用设置面板中可配置：
- **LLM 端点**: 默认 `http://localhost:11434`（支持 Ollama / omlx / 任何 OpenAI 兼容 API）
- **模型名称**: 默认 `qwen3.5-4b`
- **VAD 灵敏度**: 0.1 ~ 0.9
- **TTS 开关**: 可关闭语音朗读

## 快捷键

| 快捷键 | 功能 |
|--------|------|
| ⌥Space | 开始/停止录音 |
| 点击菜单栏图标 | 打开/关闭浮窗 |

## 开发说明

### 无 sherpa-onnx 也能运行

项目使用 `#if canImport(SherpaOnnxC)` 条件编译。未链接 sherpa-onnx 时：
- VAD 回退到基于能量的简单检测
- ASR/TTS 返回占位内容
- LLM 对话功能完全可用

这样开发 UI 和 LLM 集成时不需要先编译 sherpa-onnx。

### 后期扩展

- **图片识别**: 切换到视觉 LLM（llava / qwen2-vl），拖拽图片到浮窗
- **视频理解**: 关键帧提取 + 逐帧送入视觉 LLM
