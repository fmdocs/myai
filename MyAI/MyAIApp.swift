import SwiftUI

@main
struct MyAIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            SettingsView()
                .environmentObject(appDelegate.appState)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    var popover: NSPopover!
    let appState = AppState()
    private var pipeline: VoicePipeline?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 迁移旧设置
        appState.migrateSettingsIfNeeded()
        // 加载对话历史
        appState.loadMessages()
        // 创建菜单栏图标
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "mic.circle", accessibilityDescription: "MyAI")
            button.action = #selector(togglePopover(_:))
            button.target = self
        }

        // 创建 Popover
        popover = NSPopover()
        popover.contentSize = NSSize(width: 380, height: 520)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: PopoverView()
                .environmentObject(appState)
        )

        // 初始化语音管道
        initializePipeline()

        // 监听录音按钮通知
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleToggleRecording),
            name: .toggleRecording, object: nil
        )

        // 监听测试 LLM 按钮通知
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleTestLLM),
            name: .testLLM, object: nil
        )

        // 注册全局快捷键 ⌥Space
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.modifierFlags.contains(.option) && event.keyCode == 49 {
                self?.toggleRecording()
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.modifierFlags.contains(.option) && event.keyCode == 49 {
                self?.toggleRecording()
                return nil
            }
            return event
        }
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    @objc private func handleToggleRecording() {
        toggleRecording()
    }

    @objc private func handleTestLLM() {
        print("[App] 测试 LLM 按钮点击")
        pipeline?.testLLM()
    }

    private func toggleRecording() {
        // 全双工模式：麦克风始终开启，按钮控制是否响应语音
        appState.isTalkMode.toggle()
        if appState.isTalkMode {
            pipeline?.startListening()
            appState.statusText = "对话中..."
            print("[App] 全双工模式 ON")
        } else {
            pipeline?.stopListening()
            pipeline?.interruptPlayback()
            appState.statusText = "已暂停"
            print("[App] 全双工模式 OFF")
        }
    }

    private func initializePipeline() {
        do {
            pipeline = try VoicePipeline(appState: appState)
            appState.statusText = "就绪"
            // 自动开启全双工模式
            pipeline?.startListening()
            appState.isTalkMode = true
            print("[App] 自动启动全双工模式")
        } catch {
            appState.statusText = "初始化失败: \(error.localizedDescription)"
        }
    }
}