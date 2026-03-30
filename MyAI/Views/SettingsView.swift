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
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Group {
                    Text("LLM 后端")
                        .font(.headline)
                    Picker("API 格式", selection: $appState.llmAPIFormat) {
                        ForEach(LLMAPIFormat.allCases) { f in
                            Text(f.rawValue).tag(f.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Group {
                    Text("连接配置")
                        .font(.headline)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("API 地址")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("http://localhost:8080/v1", text: $appState.llmEndpoint)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("模型名称")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        TextField("gpt-4o, qwen3", text: $appState.llmModel)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("API Key（可选）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        SecureField("", text: $appState.llmAPIKey)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                Group {
                    Text("生成参数")
                        .font(.headline)

                    HStack {
                        Text("Temperature")
                        Spacer()
                        Text(String(format: "%.1f", appState.llmTemperature))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $appState.llmTemperature, in: 0...2.0, step: 0.1)

                    HStack {
                        Text("最大 Tokens")
                        Spacer()
                        TextField("", value: $appState.llmMaxTokens, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("启用思考模式", isOn: $appState.llmEnableThinking)
                        Text("关闭后响应更快，适合日常对话")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Group {
                    Text("提示词")
                        .font(.headline)
                    TextEditor(text: $appState.llmSystemPrompt)
                        .font(.body)
                        .frame(height: 80)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                        )
                }
            }
            .padding()
        }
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
                    Text("历史消息")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                    if appState.isLoadingMessages {
                        HStack(spacing: 8) {
                            ProgressView()
                                .scaleEffect(0.8)
                            Text("加载中...")
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Text("\(appState.messages.count) 条")
                            .font(.headline)
                            .foregroundColor(.primary)
                    }
                }

                Button("导出对话记录") {
                    if let url = appState.exportMessages() {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .buttonStyle(.bordered)
                .disabled(appState.messages.isEmpty || appState.isLoadingMessages)
                .controlSize(.large)

                Button("清空历史消息") {
                    appState.clearMessages()
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.isLoadingMessages)
                .controlSize(.large)
            }

            Section("MLX 本地模型") {
                Text("使用 Apple MLX 框架在 Apple Silicon 上本地运行")
                    .font(.caption)
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ASR 模型")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(appState.asrModelRepo)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(8)
                            .background(Color.secondary.opacity(0.1))
                            .cornerRadius(6)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("TTS 模型")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(appState.ttsModelRepo)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(8)
                            .background(Color.secondary.opacity(0.1))
                            .cornerRadius(6)
                    }
                }
            }

            Section("模型缓存") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("缓存目录")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    let cacheDir = NSHomeDirectory() + "/Library/Caches/com.myai.assistant"
                    Text(cacheDir)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .background(Color.secondary.opacity(0.1))
                        .cornerRadius(6)

                    Button("在 Finder 中打开") {
                        let cacheDir = NSHomeDirectory() + "/Library/Caches/com.myai.assistant"
                        NSWorkspace.shared.open(URL(fileURLWithPath: cacheDir))
                    }
                    .buttonStyle(.bordered)
                }
            }

            Section("快捷键") {
                HStack {
                    Text("开始/停止录音")
                        .font(.subheadline)
                    Spacer()
                    HStack(spacing: 4) {
                        Text("⌥")
                            .font(.system(.body, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.15))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                        Text("Space")
                            .font(.system(.body, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.15))
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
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
