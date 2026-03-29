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
                do {
                    let request = try buildRequest(messages: messages)
                    print("[LLM] 请求: \(request.url?.absoluteString ?? "nil")")
                    let (bytes, response) = try await session.bytes(for: request)

                    guard let httpResponse = response as? HTTPURLResponse,
                          (200...299).contains(httpResponse.statusCode) else {
                        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                        print("[LLM] ✗ HTTP 错误: \(statusCode)")
                        continuation.finish(throwing: LLMError.httpError(statusCode))
                        return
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
                } catch {
                    print("[LLM] ✗ 请求失败: \(error)")
                    continuation.finish(throwing: error)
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
    /// 也支持 Qwen3 的 reasoning_content 字段
    private var isThinking = false
    private func parseOpenAILine(_ line: String) -> String? {
        guard line.hasPrefix("data: ") else { return nil }
        let jsonStr = String(line.dropFirst(6))
        if jsonStr == "[DONE]" {
            isThinking = false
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
                print("[LLM] Qwen3 思考中...")
            }
            return nil  // 跳过思考内容
        }

        if let content = delta["content"] as? String {
            if isThinking {
                isThinking = false
                print("[LLM] Qwen3 思考完成，开始输出回复")
            }
            return content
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

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的 API 地址"
        case .httpError(let code): return "HTTP 错误: \(code)"
        case .noResponse: return "LLM 无响应"
        }
    }
}
