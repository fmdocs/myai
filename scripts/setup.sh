#!/bin/bash
# setup.sh — MyAI 语音助手环境搭建脚本
# 用法: chmod +x scripts/setup.sh && ./scripts/setup.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
MODELS_DIR="$HOME/Library/Application Support/MyAI/models"
SHERPA_DIR="$PROJECT_DIR/third_party/sherpa-onnx"

echo "========================================="
echo "  MyAI 语音助手 — 环境搭建"
echo "========================================="

# ── 1. 检查依赖 ──
echo ""
echo "[1/5] 检查系统依赖..."

if ! command -v cmake &>/dev/null; then
    echo "  安装 cmake..."
    brew install cmake
fi

if ! command -v git &>/dev/null; then
    echo "  错误: 需要安装 git"
    exit 1
fi

echo "  ✓ 系统依赖就绪"

# ── 2. 克隆并编译 sherpa-onnx ──
echo ""
echo "[2/5] 编译 sherpa-onnx..."

mkdir -p "$PROJECT_DIR/third_party"

if [ ! -d "$SHERPA_DIR" ]; then
    echo "  克隆 sherpa-onnx..."
    git clone --depth 1 https://github.com/k2-fsa/sherpa-onnx.git "$SHERPA_DIR"
fi

cd "$SHERPA_DIR"

if [ ! -d "build-swift-macos/install" ]; then
    echo "  编译中（这可能需要几分钟）..."
    bash ./build-swift-macos.sh
fi

echo "  ✓ sherpa-onnx 编译完成"

# ── 3. 创建模型目录 ──
echo ""
echo "[3/5] 创建模型目录..."

mkdir -p "$MODELS_DIR/vad"
mkdir -p "$MODELS_DIR/asr"
mkdir -p "$MODELS_DIR/tts"

echo "  模型目录: $MODELS_DIR"
echo "  ✓ 目录已创建"

# ── 4. 下载模型文件 ──
echo ""
echo "[4/5] 下载模型文件..."

# VAD 模型
VAD_MODEL="$MODELS_DIR/vad/silero_vad.onnx"
if [ ! -f "$VAD_MODEL" ]; then
    echo "  下载 Silero VAD 模型..."
    curl -L -o "$VAD_MODEL" \
        "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx"
    echo "  ✓ VAD 模型已下载"
else
    echo "  ✓ VAD 模型已存在"
fi

# ASR 模型 (SenseVoice)
ASR_MODEL="$MODELS_DIR/asr/model.onnx"
if [ ! -f "$ASR_MODEL" ]; then
    echo "  下载 SenseVoice ASR 模型..."
    echo "  提示: SenseVoice 模型较大(~200MB)，请手动下载:"
    echo "    https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models"
    echo "    下载 sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17.tar.bz2"
    echo "    解压后将 model.onnx 和 tokens.txt 放入: $MODELS_DIR/asr/"
    echo ""
else
    echo "  ✓ ASR 模型已存在"
fi

# TTS 模型 (MeloTTS)
TTS_MODEL="$MODELS_DIR/tts/model.onnx"
if [ ! -f "$TTS_MODEL" ]; then
    echo "  下载 MeloTTS 模型..."
    echo "  提示: MeloTTS 模型请手动下载:"
    echo "    https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models"
    echo "    下载 sherpa-onnx-vits-melo-tts-zh_en.tar.bz2"
    echo "    解压后将文件放入: $MODELS_DIR/tts/"
    echo ""
else
    echo "  ✓ TTS 模型已存在"
fi

# ── 5. 检查 LLM 服务 ──
echo ""
echo "[5/5] 检查 LLM 服务..."

# if command -v ollama &>/dev/null; then
#     echo "  ✓ Ollama 已安装"
#     if curl -s http://localhost:8000/v1/models &>/dev/null; then
#         echo "  ✓ Omlx 服务运行中"
#     else
#         echo "  ⚠ Omlx 未运行，请执行: omlx serve"
#     fi
# elif command -v omlx &>/dev/null; then
#     echo "  ✓ omlx 已安装"
# else
#     echo "  ⚠ 未检测到 LLM 服务 (ollama/omlx)"
#     echo "    安装 Ollama: brew install ollama"
#     echo "    拉取模型:    ollama pull qwen3.5-4b"
# fi

# ── 完成 ──
echo ""
echo "========================================="
echo "  环境搭建完成！"
echo "========================================="
echo ""
echo "下一步："
echo "  1. 用 Xcode 打开项目 (File → New → Project from Existing Files)"
echo "     或使用 xcodegen 生成 .xcodeproj"
echo "  2. 在 Build Settings 中配置:"
echo "     - Bridging Header: MyAI/Bridging/SherpaOnnx-Bridging-Header.h"
echo "     - Library Search Paths: $SHERPA_DIR/build-swift-macos/install/lib"
echo "     - Header Search Paths: $SHERPA_DIR/build-swift-macos/install/include"
echo "     - Other Linker Flags: -lsherpa-onnx -lonnxruntime -lc++"
echo "  3. 下载并放置模型文件到 $MODELS_DIR"
echo "  4. 启动 LLM 服务: ollama serve && ollama pull qwen3.5-4b"
echo "  5. 运行项目！"
echo ""
