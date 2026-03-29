import Foundation

/// LLM 客户端 — 兼容 OpenAI API / Ollama API / Claude API
/// 支持流式 NDJSON 响应
final class LLMClient {
    enum APIFormat {
        case openAI     // /v1/chat/completions (OpenAI / omlx / vLLM)
        case ollama     // /api/chat (Ollama 原生)
    }

    struct Config {
        var endpoint: String = "http://localhost:8000"
        var model: String = "Qwen3.5-4B"
        var apiFormat: APIFormat = .openAI
        var apiKey: String? = nil
        var temperature: Double = 0.7
        var maxTokens: Int = 2048
        var enableThinking: Bool = false
    }

    private var config: Config
    private var session: URLSession
    private var currentTask: URLSessionDataTask?

    init(config: Config = Config()) {
        self.config = config
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = 120
        self.session = URLSession(configuration: sessionConfig)
    }

    func updateConfig(_ config: Config) {
        self.config = config
    }

    /// 流式聊天 — 使用 AsyncThrowingStream 逐 token 返回
    func chatStream(messages: [ChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let maxRetries = 1 // 减少重试次数，避免重复请求
                var retryCount = 0
                
                while retryCount < maxRetries {
                    do {
                        // 检查是否已被取消
                        if Task.isCancelled {
                            continuation.finish()
                            return
                        }
                        
                        let request = try buildRequest(messages: messages)
                        // 打印完整的请求内容
                        print("[LLM] 请求: \(request.url?.absoluteString ?? "nil") (尝试 \(retryCount + 1)/\(maxRetries))")
                        print("[LLM] 消息数量: \(messages.count)")
                        for (index, message) in messages.enumerated() {
                            print("[LLM] 消息 \(index): \(message.role.rawValue) - \(message.content.count) 字符")
                        }
                        // 估算token数（粗略估算：1 token ≈ 4 字符）
                        let totalChars = messages.reduce(0) { $0 + $1.content.count }
                        let estimatedTokens = totalChars / 4
                        print("[LLM] 估算token数: \(estimatedTokens)")
                        
                        // 添加超时处理
                        let timeoutTask = Task {
                            try await Task.sleep(nanoseconds: 60 * 1_000_000_000) // 60秒超时
                            throw LLMError.timeout
                        }
                        
                        let (bytes, response) = try await withThrowingTaskGroup(of: (URLSession.AsyncBytes, URLResponse).self) {
                            group in
                            group.addTask { try await self.session.bytes(for: request) }
                            group.addTask { try await timeoutTask.value; fatalError("Timeout should have thrown an error") }
                            let result = try await group.next()!
                            timeoutTask.cancel()
                            return result
                        }

                        guard let httpResponse = response as? HTTPURLResponse,
                              (200...299).contains(httpResponse.statusCode) else {
                            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                            print("[LLM] ✗ HTTP 错误: \(statusCode)")
                            throw LLMError.httpError(statusCode)
                        }
                        print("[LLM] HTTP \(httpResponse.statusCode)，开始接收流...")

                        for try await line in bytes.lines {
                            if Task.isCancelled {
                                continuation.finish()
                                return
                            }
                            if let token = parseLine(line) {
                                continuation.yield(token)
                            }
                        }
                        continuation.finish()
                        return
                    } catch {
                        print("[LLM] ✗ 请求失败: \(error)")
                        retryCount += 1
                        if retryCount < maxRetries {
                            print("[LLM] 重试中... (\(retryCount)/\(maxRetries))")
                            try await Task.sleep(nanoseconds: 2 * 1_000_000_000) // 2秒后重试
                        } else {
                            continuation.finish(throwing: error)
                            return
                        }
                    }
                }
            }
        }
    }

    /// 取消当前请求
    func cancel() {
        currentTask?.cancel()
        currentTask = nil
    }

    // MARK: - Private

    private func buildRequest(messages: [ChatMessage]) throws -> URLRequest {
        let url: URL
        let body: [String: Any]

        switch config.apiFormat {
        case .openAI:
            guard let u = URL(string: "\(config.endpoint)/v1/chat/completions") else {
                throw LLMError.invalidURL
            }
            url = u
            var bodyDict: [String: Any] = [
                "model": config.model,
                "messages": messages.map { ["role": $0.role.rawValue, "content": $0.content] },
                "stream": true,
                "temperature": config.temperature,
                "max_tokens": config.maxTokens
            ]
            // 关闭 Qwen3 思考模式以加速响应
            if !config.enableThinking {
                bodyDict["chat_template_kwargs"] = ["enable_thinking": false]
            }
            body = bodyDict

        case .ollama:
            guard let u = URL(string: "\(config.endpoint)/api/chat") else {
                throw LLMError.invalidURL
            }
            url = u
            body = [
                "model": config.model,
                "messages": messages.map { ["role": $0.role.rawValue, "content": $0.content] },
                "stream": true,
                "options": [
                    "temperature": config.temperature,
                    "num_predict": config.maxTokens
                ]
            ]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let apiKey = config.apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func parseLine(_ line: String) -> String? {
        switch config.apiFormat {
        case .openAI:
            return parseOpenAILine(line)
        case .ollama:
            return parseOllamaLine(line)
        }
    }

    /// 解析 OpenAI SSE 格式: data: {"choices":[{"delta":{"content":"..."}}]}
    /// 支持 Qwen3 的 reasoning_content 字段和 <!-- thinking --> 标签
    private var isThinking = false
    private var thinkingBuffer = ""
    private func parseOpenAILine(_ line: String) -> String? {
        guard line.hasPrefix("data: ") else { return nil }
        let jsonStr = String(line.dropFirst(6))
        if jsonStr == "[DONE]" {
            if isThinking {
                print("[LLM] ⚠ 流结束但仍在思考中，丢弃思考内容")
            }
            isThinking = false
            thinkingBuffer = ""
            return nil
        }

        guard let data = jsonStr.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any] else {
            return nil
        }

        // Qwen3 thinking mode: reasoning_content 是思考过程，content 是最终回复
        if let _ = delta["reasoning_content"] as? String {
            if !isThinking {
                isThinking = true
                print("[LLM] Qwen3 思考中 (reasoning_content)...")
            }
            return nil  // 跳过思考内容
        }

        if let content = delta["content"] as? String {
            thinkingBuffer += content

            if isThinking {
                // 正在思考中，只检查结束标签
                if let thinkEnd = thinkingBuffer.range(of: "</thinking>") {
                    thinkingBuffer = String(thinkingBuffer[thinkEnd.upperBound...])
                    isThinking = false
                    print("[LLM] Qwen3 思考完成，开始输出回复")
                    // 返回思考标签后的内容
                    if !thinkingBuffer.isEmpty {
                        let result = thinkingBuffer
                        thinkingBuffer = ""
                        return result
                    }
                    return nil
                }
                return nil  // 仍在思考，不返回
            } else {
                // 正常模式，检查是否有思考开始标签
                if let thinkStart = thinkingBuffer.range(of: "<!-- thinking -->") {
                    let before = String(thinkingBuffer[thinkingBuffer.startIndex..<thinkStart.lowerBound])
                    thinkingBuffer = String(thinkingBuffer[thinkStart.upperBound...])
                    isThinking = true
                    print("[LLM] Qwen3 思考中 (content tag)...")
                    // 返回思考标签之前的内容（如果有）
                    if !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return before
                    }
                    return nil
                }
                // 正常内容
                let result = thinkingBuffer
                thinkingBuffer = ""
                return result.isEmpty ? nil : result
            }
        }

        return nil
    }

    /// 解析 Ollama NDJSON 格式: {"message":{"content":"..."}}
    private func parseOllamaLine(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? String else {
            return nil
        }
        return content
    }
}

// MARK: - 错误类型

enum LLMError: Error, LocalizedError {
    case invalidURL
    case httpError(Int)
    case noResponse
    case timeout

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的 API 地址"
        case .httpError(let code): return "HTTP 错误: \(code)"
        case .noResponse: return "LLM 无响应"
        case .timeout: return "请求超时"
        }
    }
}