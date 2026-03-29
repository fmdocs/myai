import Foundation

/// 对话管理器 — 维护对话历史、系统提示词、上下文窗口
final class ConversationManager {
    private var history: [ChatMessage] = []
    private let maxHistoryRounds: Int = 3 // 减少历史轮数，避免发送过多token

    var systemPrompt: ChatMessage = ChatMessage(
        role: .system,
        content: """
        你是一个友好的 AI 助手，运行在用户的 Mac 电脑上。你擅长日常聊天和简单问答。
        请用简洁自然的中文回答，语气亲切但不啰嗦。
        如果用户的话很短或含糊，给出简短回应即可。
        不要使用 Markdown格式，用纯文本回答，不要添加包含表情符号的内容，因为你的回答会被语音朗读出来。
        """
    )

    func updateSystemPrompt(_ text: String) {
        guard !text.isEmpty else { return }
        systemPrompt = ChatMessage(role: .system, content: text)
    }

    /// 添加用户消息并返回完整消息列表（用于发送给 LLM）
    func addUserMessage(_ text: String) -> [ChatMessage] {
        let message = ChatMessage(role: .user, content: text)
        history.append(message)
        trimHistory()
        return buildMessages()
    }

    /// 添加助手消息
    func addAssistantMessage(_ text: String) {
        let message = ChatMessage(role: .assistant, content: text)
        history.append(message)
        trimHistory()
    }

    /// 获取最后一条用户消息
    var lastUserMessage: ChatMessage? {
        history.last { $0.role == .user }
    }

    /// 清空对话历史
    func clearHistory() {
        history.removeAll()
    }

    // MARK: - Private

    private func buildMessages() -> [ChatMessage] {
        var messages = [systemPrompt]
        messages.append(contentsOf: history)
        return messages
    }

    private func trimHistory() {
        // 保留最近 N 轮对话（1轮 = 1个用户 + 1个助手）
        var rounds = 0
        var cutIndex = history.count
        for i in stride(from: history.count - 1, through: 0, by: -1) {
            if history[i].role == .user {
                rounds += 1
                if rounds > maxHistoryRounds {
                    cutIndex = i
                    break
                }
            }
        }
        if cutIndex < history.count {
            history = Array(history[cutIndex...])
        }
    }
}