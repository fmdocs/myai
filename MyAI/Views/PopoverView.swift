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

            Button {
                if #available(macOS 14, *) {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                } else {
                    NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                }
                // 将设置窗口置前
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Image(systemName: "gear")
                    .font(.title3)
            }
            .buttonStyle(.plain)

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
                    if appState.messages.isEmpty {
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
            .onChange(of: appState.messages.count) { _ in
                if let lastId = appState.messages.last?.id {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
        }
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
            if appState.isRecording {
                AudioLevelBar(level: appState.audioLevel)
                    .frame(height: 6)
                    .padding(.horizontal, 16)
            }

            HStack(spacing: 16) {
                // 录音按钮
                Button {
                    NotificationCenter.default.post(name: .toggleRecording, object: nil)
                } label: {
                    ZStack {
                        Circle()
                            .fill(appState.isRecording ? Color.red : Color.accentColor)
                            .frame(width: 44, height: 44)
                            .scaleEffect(appState.isRecording ? 1.0 + CGFloat(appState.audioLevel) * 0.15 : 1.0)
                            .animation(.easeOut(duration: 0.1), value: appState.audioLevel)

                        Image(systemName: appState.isRecording ? "stop.fill" : "mic.fill")
                            .font(.title3)
                            .foregroundColor(.white)
                    }
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.isRecording ? "点击停止录音" : "点击开始对话")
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
