import Foundation
import MLX
import MLXNN
import MLXAudioSTT
import MLXAudioCore
import MLXAudioTTS
import MLXLMCommon
import Tokenizers

// MARK: - ASR 封装 (MLX Audio)

/// 使用 mlx-audio-swift 的 Qwen3ASRModel 进行语音识别
/// Qwen3-ASR 支持中英日韩德法西葡等多语言
final class MLXAudioASRWrapper {
    private var model: Qwen3ASRModel?

    /// 从 HuggingFace 仓库或本地路径加载模型（异步）
    /// - modelRepo: HuggingFace repo ID（如 "mlx-community/Qwen3-ASR-1.7B-8bit"）或本地目录绝对路径
    func initialize(modelRepo: String) async throws {
        let path = (modelRepo as NSString).expandingTildeInPath

        if FileManager.default.fileExists(atPath: path) {
            print("[MLX-ASR] 从本地路径加载: \(path)")
            model = try await Self.loadQwen3ASRFromLocal(modelDir: URL(fileURLWithPath: path))
        } else {
            print("[MLX-ASR] 从 HuggingFace 加载: \(modelRepo)")
            model = try await Qwen3ASRModel.fromPretrained(modelRepo)
        }
        print("[MLX-ASR] Qwen3-ASR 模型加载完成")
    }

    /// 从本地目录直接加载 Qwen3-ASR 模型（绕过 HuggingFace 下载）
    private static func loadQwen3ASRFromLocal(modelDir: URL) async throws -> Qwen3ASRModel {
        // 1. 生成 tokenizer.json（从 vocab.json + merges.txt + tokenizer_config.json，正确包含 added_tokens）
        try Self.generateTokenizerJSONIfMissing(in: modelDir)

        // 2. 加载 config
        let configData = try Data(contentsOf: modelDir.appendingPathComponent("config.json"))
        let config = try JSONDecoder().decode(Qwen3ASRConfig.self, from: configData)

        // 3. 创建模型
        let model = Qwen3ASRModel(config)

        // 4. 加载 tokenizer
        model.tokenizer = try await AutoTokenizer.from(modelFolder: modelDir)

        // 5. 加载 safetensors 权重
        var weights: [String: MLXArray] = [:]
        let files = try FileManager.default.contentsOfDirectory(at: modelDir, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "safetensors" {
            let fileWeights = try MLX.loadArrays(url: file)
            weights.merge(fileWeights) { _, new in new }
        }

        // 6. 清洗权重（去掉 thinker 前缀、跳过已绑定的 lm_head）
        let skipLmHead = config.textConfig.tieWordEmbeddings
        let sanitizedWeights = Qwen3ASRModel.sanitize(weights: weights, skipLmHead: skipLmHead)

        // 7. 应用 per-layer 量化（8bit/4bit 模型需要）
        if config.perLayerQuantization != nil {
            quantize(model: model) { path, _ in
                if path.hasPrefix("audio_tower") { return nil }
                if sanitizedWeights["\(path).scales"] != nil {
                    return config.perLayerQuantization?.quantization(layer: path)?.asTuple
                }
                return nil
            }
        }

        // 8. 加载权重到模型
        try model.update(parameters: ModuleParameters.unflattened(sanitizedWeights), verify: .all)
        eval(model)

        return model
    }

    /// 从 vocab.json + merges.txt + tokenizer_config.json 生成 tokenizer.json
    /// 包含 added_tokens_decoder 中的特殊 token（如 <|audio_pad|>, <|im_end|> 等）
    private static func generateTokenizerJSONIfMissing(in modelDir: URL) throws {
        let tokenizerJSONPath = modelDir.appendingPathComponent("tokenizer.json")
        guard !FileManager.default.fileExists(atPath: tokenizerJSONPath.path) else { return }

        let vocabURL = modelDir.appendingPathComponent("vocab.json")
        let mergesURL = modelDir.appendingPathComponent("merges.txt")
        let tokenizerConfigURL = modelDir.appendingPathComponent("tokenizer_config.json")

        guard FileManager.default.fileExists(atPath: vocabURL.path),
              FileManager.default.fileExists(atPath: mergesURL.path) else { return }

        let vocabData = try Data(contentsOf: vocabURL)
        let vocabString = String(data: vocabData, encoding: .utf8) ?? "{}"

        let mergesText = try String(contentsOf: mergesURL, encoding: .utf8)
        let mergeLines = mergesText.components(separatedBy: "\n")
            .filter { !$0.hasPrefix("#") && !$0.isEmpty }
        let mergesJSON = mergeLines.map { line -> String in
            let escaped = line
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }.joined(separator: ",")

        // 从 tokenizer_config.json 读取 added_tokens_decoder
        var addedTokensJSON = "[]"
        if FileManager.default.fileExists(atPath: tokenizerConfigURL.path) {
            let configData = try Data(contentsOf: tokenizerConfigURL)
            if let configDict = try JSONSerialization.jsonObject(with: configData) as? [String: Any],
               let addedTokensDecoder = configDict["added_tokens_decoder"] as? [String: Any] {
                var tokens: [(Int, [String: Any])] = []
                for (idStr, value) in addedTokensDecoder {
                    if let id = Int(idStr), let tokenDict = value as? [String: Any] {
                        let entry: [String: Any] = [
                            "id": id,
                            "content": tokenDict["content"] ?? "",
                            "single_word": tokenDict["single_word"] ?? false,
                            "lstrip": tokenDict["lstrip"] ?? false,
                            "rstrip": tokenDict["rstrip"] ?? false,
                            "normalized": tokenDict["normalized"] ?? false,
                            "special": tokenDict["special"] ?? false,
                        ]
                        tokens.append((id, entry))
                    }
                }
                tokens.sort { $0.0 < $1.0 }
                let tokenData = try JSONSerialization.data(withJSONObject: tokens.map { $0.1 }, options: [])
                addedTokensJSON = String(data: tokenData, encoding: .utf8) ?? "[]"
            }
        }

        let preTokenizerPattern = "(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\\r\\n\\p{L}\\p{N}]?\\p{L}+|\\p{N}{1,3}| ?[^\\s\\p{L}\\p{N}]+[\\r\\n]*|\\s*[\\r\\n]+|\\s+(?!\\S)|\\s+"
        let escapedPattern = preTokenizerPattern
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let tokenizerJSON = """
        {
          "version": "1.0",
          "truncation": null,
          "padding": null,
          "added_tokens": \(addedTokensJSON),
          "normalizer": {"type": "NFC"},
          "pre_tokenizer": {
            "type": "Sequence",
            "pretokenizers": [
              {
                "type": "Split",
                "pattern": {"Regex": "\(escapedPattern)"},
                "behavior": "Isolated",
                "invert": false
              },
              {
                "type": "ByteLevel",
                "add_prefix_space": false,
                "trim_offsets": true,
                "use_regex": false
              }
            ]
          },
          "post_processor": null,
          "decoder": {
            "type": "ByteLevel",
            "add_prefix_space": true,
            "trim_offsets": true,
            "use_regex": true
          },
          "model": {
            "type": "BPE",
            "dropout": null,
            "unk_token": null,
            "continuing_subword_prefix": "",
            "end_of_word_suffix": "",
            "fuse_unk": false,
            "byte_fallback": false,
            "vocab": \(vocabString),
            "merges": [\(mergesJSON)]
          }
        }
        """
        try tokenizerJSON.write(to: tokenizerJSONPath, atomically: true, encoding: .utf8)
        print("[MLX-ASR] 已生成 tokenizer.json (包含 added_tokens)")
    }

    /// 识别一段音频（[Float] 16kHz mono），返回文本（在后台线程调用）
    func recognize(samples: [Float], sampleRate: Int = 16000) -> String {
        guard let model = model else {
            print("[MLX-ASR] ⚠ 模型未加载，无法识别")
            return "[ASR 未就绪 - MLX Audio 模型未加载]"
        }

        let durationSec = Double(samples.count) / Double(sampleRate)
        // 检查音频数据是否有效（不是全零/静音）
        let maxVal = samples.map { abs($0) }.max() ?? 0
        let rms = sqrt(samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(samples.count, 1)))
        print("[MLX-ASR] 开始识别: \(samples.count) samples (\(String(format: "%.1f", durationSec))秒) maxAbs=\(String(format: "%.4f", maxVal)) rms=\(String(format: "%.6f", rms))")

        guard maxVal > 0.001 else {
            print("[MLX-ASR] ⚠ 音频数据几乎是静音 (max=\(String(format: "%.4f", maxVal)))，跳过识别")
            return ""
        }

        let audio = MLXArray(samples)
        // 强制指定中文，避免语言检测失败
        let result = model.generate(
            audio: audio,
            maxTokens: 8192,
            temperature: 0.0,
            language: "zh",
            chunkDuration: 1200.0,
            minChunkDuration: 0.5
        )
        print("[MLX-ASR] generate 原始输出: '\(result.text)' (length=\(result.text.count)) genTokens=\(result.generationTokens)")
        var text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 过滤 Qwen3-ASR 输出中的特殊 token（如 <|im_end|>, <|im_start|>, <think/> 等）
        text = text.replacingOccurrences(of: "<\\|[^>]*\\|>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            print("[MLX-ASR] ⚠ 过滤特殊 token 后结果为空！原始: '\(result.text)'")
        } else {
            print("[MLX-ASR] 识别结果: '\(text)'")
        }
        return text
    }
}

// MARK: - TTS 封装 (MLX Audio)

/// 使用 mlx-audio-swift 的 TTS 模型进行语音合成
final class MLXAudioTTSWrapper {
    private var model: (any SpeechGenerationModel)?

    /// 从 HuggingFace 仓库加载 TTS 模型（异步）
    func initialize(modelRepo: String) async throws {
        print("[MLX-TTS] 加载模型: \(modelRepo)")
        model = try await TTS.loadModel(modelRepo: modelRepo)
        print("[MLX-TTS] 模型加载完成, sampleRate=\(model?.sampleRate ?? 0)")
    }

    /// 合成语音，返回 PCM samples 和采样率（异步）
    /// - Parameters:
    ///   - text: 要合成的文本
    ///   - speed: 语速（暂由外部通过 AudioEngine 调整）
    ///   - voice: 音色描述指令（VoiceDesign 模式）
    func synthesize(text: String, speed: Float = 1.0, voice: String? = nil) async -> (samples: [Float], sampleRate: Int)? {
        guard let model = model else { return nil }

        do {
            // 使用模型默认参数，仅覆盖 temperature=0 确保音色一致性
            let defaultParams = model.defaultGenerationParameters
            let genParams = GenerateParameters(
                maxTokens: defaultParams.maxTokens,
                temperature: 0.0,
                topP: defaultParams.topP,
                repetitionPenalty: defaultParams.repetitionPenalty
            )
            print("[MLX-TTS] 合成: '\(text.prefix(30))...' voice=\(voice?.prefix(20) ?? "nil")")
            let audio = try await model.generate(
                text: text,
                voice: voice,
                refAudio: nil,
                refText: nil,
                language: "Chinese",
                generationParameters: genParams
            )
            let sampleRate = model.sampleRate
            let samples = audio.asArray(Float.self)
            print("[MLX-TTS] 合成完成: \(samples.count) samples, \(sampleRate)Hz")
            return (samples, sampleRate)
        } catch {
            print("[MLX-TTS] 合成失败: \(error)")
            return nil
        }
    }
}

// MARK: - 错误类型

enum MLXAudioError: Error, LocalizedError {
    case modelNotInitialized(String)
    case modelNotSupported(String)
    case modelNotFound(String)

    var errorDescription: String? {
        switch self {
        case .modelNotInitialized(let msg): return "MLX Audio 模型未初始化: \(msg)"
        case .modelNotSupported(let msg): return "不支持的模型操作: \(msg)"
        case .modelNotFound(let path): return "模型未找到: \(path)"
        }
    }
}
