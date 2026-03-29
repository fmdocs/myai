import SwiftUI

/// 设置面板视图
struct SettingsView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        TabView {
            vadSettings
                .tabItem { Label("VAD", systemImage: "waveform") }
            asrSettings
                .tabItem { Label("ASR", systemImage: "mic") }
            llmSettings
                .tabItem { Label("LLM", systemImage: "brain") }
            ttsSettings
                .tabItem { Label("TTS", systemImage: "speaker.wave.2") }
            modelFileSettings
                .tabItem { Label("模型文件", systemImage: "folder") }
        }
        .frame(width: 520, height: 420)
    }

    // MARK: - VAD

    private var vadSettings: some View {
        Form {
            Section("语音活动检测后端") {
                Picker("后端", selection: $appState.vadBackend) {
                    ForEach(VADBackend.allCases) { b in
                        Text(b.rawValue).tag(b.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)

                if appState.vadBackend == VADBackend.sherpaOnnx.rawValue {
                    modelStatusRow("Silero VAD", file: "vad/silero_vad.onnx")
                    HStack {
                        Text("阈值")
                        Slider(value: $appState.vadThreshold, in: 0.1...0.9, step: 0.05)
                        Text(String(format: "%.2f", appState.vadThreshold))
                            .monospacedDigit().frame(width: 40)
                    }
                }

                if appState.vadBackend == VADBackend.energy.rawValue {
                    HStack {
                        Text("能量阈值")
                        Slider(value: $appState.vadSpeechThreshold, in: 0.00005...0.005, step: 0.00005)
                        Text(String(format: "%.5f", appState.vadSpeechThreshold))
                            .monospacedDigit().frame(width: 70)
                    }
                }

                HStack {
                    Text("最短语音时长 (秒)")
                    Slider(value: $appState.vadMinSpeechDuration, in: 0.05...1.0, step: 0.05)
                    Text(String(format: "%.2f", appState.vadMinSpeechDuration))
                        .monospacedDigit().frame(width: 40)
                }
                HStack {
                    Text("最短静音时长 (秒)")
                    Slider(value: $appState.vadMinSilenceDuration, in: 0.1...2.0, step: 0.1)
                    Text(String(format: "%.1f", appState.vadMinSilenceDuration))
                        .monospacedDigit().frame(width: 40)
                }
            }

            restartHint
        }
        .padding()
    }

    // MARK: - ASR

    private var asrSettings: some View {
        Form {
            Section("语音识别后端") {
                Picker("后端", selection: $appState.asrBackend) {
                    ForEach(ASRBackend.allCases) { b in
                        Text(b.rawValue).tag(b.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)

                if appState.asrBackend == ASRBackend.sherpaOnnx.rawValue {
                    modelStatusRow("SenseVoice", file: "asr/model.int8.onnx")
                    modelStatusRow("Tokens", file: "asr/tokens.txt")
                }

                if appState.asrBackend == ASRBackend.appleSpeech.rawValue {
                    TextField("语言标识", text: $appState.asrLanguage)
                        .textFieldStyle(.roundedBorder)
                    Text("常用：zh-Hans (中文), en-US (英文), ja-JP (日文)")
                        .font(.caption).foregroundColor(.secondary)
                }
            }

            restartHint
        }
        .padding()
    }

    // MARK: - LLM

    private var llmSettings: some View {
        Form {
            Section("LLM 后端") {
                Picker("API 格式", selection: $appState.llmAPIFormat) {
                    ForEach(LLMAPIFormat.allCases) { f in
                        Text(f.rawValue).tag(f.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)
            }

            Section("连接") {
                TextField("API 地址", text: $appState.llmEndpoint)
                    .textFieldStyle(.roundedBorder)
                TextField("模型名称", text: $appState.llmModel)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    SecureField("API Key（可选）", text: $appState.llmAPIKey)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Section("参数") {
                HStack {
                    Text("Temperature")
                    Slider(value: $appState.llmTemperature, in: 0...2.0, step: 0.1)
                    Text(String(format: "%.1f", appState.llmTemperature))
                        .monospacedDigit().frame(width: 30)
                }
                HStack {
                    Text("最大 Tokens")
                    Spacer()
                    TextField("", value: $appState.llmMaxTokens, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                }
                Toggle("启用思考模式 (Qwen3 thinking)", isOn: $appState.llmEnableThinking)
                    Text("关闭后响应更快，适合日常对话")
                        .font(.caption).foregroundColor(.secondary)
            }

            Section("系统提示词") {
                TextEditor(text: $appState.llmSystemPrompt)
                    .font(.body)
                    .frame(height: 60)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            }
        }
        .padding()
    }

    // MARK: - TTS

    private var ttsSettings: some View {
        Form {
            Section("语音合成后端") {
                Picker("后端", selection: $appState.ttsBackend) {
                    ForEach(TTSBackend.allCases) { b in
                        Text(b.rawValue).tag(b.rawValue)
                    }
                }
                .pickerStyle(.radioGroup)

                if appState.ttsBackend == TTSBackend.sherpaOnnx.rawValue {
                    modelStatusRow("MeloTTS", file: "tts/model.onnx")
                    HStack {
                        Text("语速")
                        Slider(value: $appState.ttsSpeed, in: 0.5...2.0, step: 0.1)
                        Text(String(format: "%.1f", appState.ttsSpeed))
                            .monospacedDigit().frame(width: 30)
                    }
                    HStack {
                        Text("Speaker ID")
                        Spacer()
                        TextField("", value: $appState.ttsSpeakerId, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                    }
                }

                if appState.ttsBackend == TTSBackend.system.rawValue {
                    HStack {
                        Text("语速")
                        Slider(value: $appState.ttsSpeed, in: 0.3...1.0, step: 0.05)
                        Text(String(format: "%.2f", appState.ttsSpeed))
                            .monospacedDigit().frame(width: 40)
                    }
                }
            }

            restartHint
        }
        .padding()
    }

    // MARK: - Model Files

    private var modelFileSettings: some View {
        Form {
            Section("Sherpa-ONNX 模型文件目录") {
                let modelsDir = VoicePipeline.modelsDirectory()
                Text(modelsDir)
                    .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                Button("在 Finder 中打开") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: modelsDir))
                }
            }

            Section("模型状态") {
                modelStatusRow("VAD (Silero)", file: "vad/silero_vad.onnx")
                modelStatusRow("ASR (SenseVoice)", file: "asr/model.int8.onnx")
                modelStatusRow("ASR Tokens", file: "asr/tokens.txt")
                modelStatusRow("TTS (MeloTTS)", file: "tts/model.onnx")
            }

            Section("快捷键") {
                HStack {
                    Text("开始/停止录音")
                    Spacer()
                    Text("⌥ Space")
                        .foregroundColor(.secondary).padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
        }
        .padding()
    }

    // MARK: - Helpers

    private var restartHint: some View {
        Text("更改后端后需重新开始录音才能生效")
            .font(.caption).foregroundColor(.orange)
    }

    private func modelStatusRow(_ name: String, file: String) -> some View {
        let path = (VoicePipeline.modelsDirectory() as NSString).appendingPathComponent(file)
        let exists = FileManager.default.fileExists(atPath: path)
        return HStack {
            Text(name)
            Spacer()
            Image(systemName: exists ? "checkmark.circle.fill" : "xmark.circle")
                .foregroundColor(exists ? .green : .red)
            Text(exists ? "已就绪" : "未安装")
                .font(.caption).foregroundColor(.secondary)
        }
    }
}
