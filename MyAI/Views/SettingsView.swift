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
            modelInfoSettings
                .tabItem { Label("模型信息", systemImage: "info.circle") }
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

                if appState.asrBackend == ASRBackend.mlx.rawValue {
                    TextField("HuggingFace 模型仓库", text: $appState.asrModelRepo)
                        .textFieldStyle(.roundedBorder)
                    Text("默认: mlx-community/GLM-ASR-Nano-2512-4bit")
                        .font(.caption).foregroundColor(.secondary)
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
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("启用思考模式 (Qwen3 thinking)", isOn: $appState.llmEnableThinking)
                    Text("关闭后响应更快，适合日常对话")
                        .font(.caption).foregroundColor(.secondary)
                }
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

                if appState.ttsBackend == TTSBackend.mlx.rawValue {
                    TextField("HuggingFace 模型仓库", text: $appState.ttsModelRepo)
                        .textFieldStyle(.roundedBorder)
                    Text("默认: mlx-community/Qwen3-TTS-12Hz-0.6B-Base-8bit")
                        .font(.caption).foregroundColor(.secondary)

                    Picker("音色预设", selection: $appState.ttsVoice) {
                        ForEach(AppState.voicePresets, id: \.name) { preset in
                            Text(preset.name).tag(preset.instruct)
                        }
                    }

                    TextField("自定义音色描述", text: $appState.ttsVoice, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...3)
                        .font(.caption)

                    HStack {
                        Text("语速")
                        Slider(value: $appState.ttsSpeed, in: 0.5...2.0, step: 0.1)
                        Text(String(format: "%.1f", appState.ttsSpeed))
                            .monospacedDigit().frame(width: 30)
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

    // MARK: - Model Info

    private var modelInfoSettings: some View {
        Form {
            Section("对话历史") {
                HStack {
                    Text("历史消息数量")
                    Spacer()
                    if appState.isLoadingMessages {
                        ProgressView()
                            .scaleEffect(0.8)
                        Text("加载中...")
                            .foregroundColor(.secondary)
                    } else {
                        Text("\(appState.messages.count) 条")
                            .foregroundColor(.secondary)
                    }
                }
                
                Button("清空历史消息") {
                    appState.clearMessages()
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.isLoadingMessages)
            }
            
            Section("MLX Audio") {
                Text("使用 Apple MLX 框架在 Apple Silicon 上运行")
                    .font(.caption).foregroundColor(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("ASR 模型: \(appState.asrModelRepo)")
                        .font(.caption).textSelection(.enabled)
                    Text("TTS 模型: \(appState.ttsModelRepo)")
                        .font(.caption).textSelection(.enabled)
                }
            }

            Section("模型缓存") {
                let cacheDir = NSHomeDirectory() + "/Library/Caches/com.myai.assistant"
                Text(cacheDir)
                    .font(.caption).foregroundColor(.secondary).textSelection(.enabled)
                Button("在 Finder 中打开") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: cacheDir))
                }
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
}
