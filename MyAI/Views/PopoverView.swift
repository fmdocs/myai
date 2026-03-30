import SwiftUI

/// 菜单栏弹出的主浮窗视图
struct PopoverView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            // 顶栏：状态 + 设置
            headerBar

            Divider()

            // 对话区域
            chatArea

            Divider()

            // 底栏：录音按钮 + 转写预览
            bottomBar
        }
        .frame(width: 380, height: 520)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack {
            Image(systemName: appState.statusIcon)
                .font(.title2)
                .foregroundColor(statusColor)
                .opacity(appState.status == .listening ? 0.6 : 1.0)
                .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true),
                           value: appState.status == .listening)

            Text(appState.status.rawValue)
                .font(.headline)
                .foregroundColor(.secondary)

            Spacer()

            // 清空历史消息按钮
            Button {
                appState.clearMessages()
            } label: {
                Image(systemName: "trash")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .help("清空历史消息")

            Button {
                appState.ttsMuted.toggle()
            } label: {
                Image(systemName: appState.ttsMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.title3)
                    .foregroundColor(appState.ttsMuted ? .orange : .secondary)
            }
            .buttonStyle(.plain)
            .help(appState.ttsMuted ? "取消静音" : "静音（不播放语音）")

            if #available(macOS 14, *) {
                SettingsLink {
                    Image(systemName: "gear")
                        .font(.title3)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Image(systemName: "gear")
                        .font(.title3)
                }
                .buttonStyle(.plain)
            }

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.title3)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Chat Area

    private var chatArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if appState.isLoadingMessages {
                        loadingView
                    } else if appState.messages.isEmpty {
                        emptyState
                    } else {
                        ForEach(appState.messages) { message in
                            ChatBubbleView(message: message)
                                .id(message.id)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .onChange(of: appState.messages.count) { _, _ in
                if let lastId = appState.messages.last?.id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
        }
    }
    
    private var loadingView: some View {
        VStack(spacing: 12) {
            Spacer()
            ProgressView()
                .scaleEffect(1.5)
            Text("正在加载历史消息...")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "waveform.circle")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.5))
            Text("按下麦克风按钮或 ⌥Space 开始对话")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        VStack(spacing: 8) {
            // 实时转写预览
            if !appState.currentTranscript.isEmpty {
                Text(appState.currentTranscript)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
            }

            // 音量级别指示器
            if appState.isTalkMode {
                AudioLevelBar(level: appState.audioLevel)
                    .frame(height: 6)
                    .padding(.horizontal, 16)
            }

            HStack(spacing: 16) {
                // 录音按钮（全双工模式）
                Button {
                    NotificationCenter.default.post(name: .toggleRecording, object: nil)
                } label: {
                    ZStack {
                        Circle()
                            .fill(appState.isTalkMode ? Color.green : Color.accentColor)
                            .frame(width: 44, height: 44)
                            .scaleEffect(appState.isTalkMode ? 1.0 + CGFloat(appState.audioLevel) * 0.15 : 1.0)
                            .animation(.easeOut(duration: 0.1), value: appState.audioLevel)

                        Image(systemName: appState.isTalkMode ? "mic.circle.fill" : "mic.slash.fill")
                            .font(.title3)
                            .foregroundColor(.white)
                    }
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.isTalkMode ? "全双工对话中" : "点击开启对话")
                        .font(.subheadline)
                    Text(appState.statusText.isEmpty ? "快捷键: ⌥Space" : appState.statusText)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                Spacer()

                // 测试 LLM 按钮
                Button {
                    NotificationCenter.default.post(name: .testLLM, object: nil)
                } label: {
                    Image(systemName: "bolt.fill")
                        .font(.caption)
                        .foregroundColor(.white)
                        .padding(6)
                        .background(Color.orange)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("测试 LLM 连接")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private var statusColor: Color {
        switch appState.status {
        case .idle: return .secondary
        case .listening: return .red
        case .thinking: return .orange
        case .speaking: return .green
        }
    }
}

// MARK: - 音量级别指示条

struct AudioLevelBar: View {
    let level: Float // 0.0 ~ 1.0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.secondary.opacity(0.2))

                RoundedRectangle(cornerRadius: 3)
                    .fill(levelColor)
                    .frame(width: geo.size.width * CGFloat(level))
                    .animation(.easeOut(duration: 0.08), value: level)
                    
                // 添加音频波形效果
                HStack(spacing: 2) {
                    ForEach(0..<10, id: \.self) {
                        index in
                        let barLevel = min(1.0, level * 1.2 - Float(index) * 0.1)
                        if barLevel > 0 {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(levelColor.opacity(0.8))
                                .frame(width: 3, height: geo.size.height * CGFloat(barLevel))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)
            }
        }
    }

    private var levelColor: Color {
        if level > 0.7 { return .red }
        if level > 0.4 { return .orange }
        return .green
    }
}

extension Notification.Name {
    static let toggleRecording = Notification.Name("toggleRecording")
    static let testLLM = Notification.Name("testLLM")
}