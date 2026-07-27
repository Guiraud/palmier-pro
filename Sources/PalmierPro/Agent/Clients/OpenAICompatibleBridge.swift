import Foundation

// MARK: - Request body (Anthropic domain → OpenAI chat completions)

enum OpenAICompatibleRequestBody {
    static func build(
        model: String,
        maxTokens: Int,
        system: String,
        tools: [AnthropicToolSchema],
        messages: [AnthropicMessage]
    ) -> [String: Any] {
        var openaiMessages: [[String: Any]] = [
            ["role": "system", "content": system]
        ]
        for message in messages {
            openaiMessages.append(contentsOf: convert(message))
        }

        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": true,
            "messages": openaiMessages,
        ]
        if !tools.isEmpty {
            body["tools"] = tools.map { tool in
                [
                    "type": "function",
                    "function": [
                        "name": tool.name,
                        "description": tool.description,
                        "parameters": tool.inputSchema,
                    ] as [String: Any],
                ] as [String: Any]
            }
        }
        return body
    }

    static func convert(_ message: AnthropicMessage) -> [[String: Any]] {
        switch message.role {
        case .assistant:
            return [convertAssistant(message.content)]
        case .user:
            return convertUser(message.content)
        }
    }

    private static func convertAssistant(_ blocks: [[String: Any]]) -> [String: Any] {
        var textParts: [String] = []
        var toolCalls: [[String: Any]] = []
        for block in blocks {
            guard let type = block["type"] as? String else { continue }
            switch type {
            case "text":
                if let text = block["text"] as? String, !text.isEmpty {
                    textParts.append(text)
                }
            case "tool_use":
                let id = block["id"] as? String ?? UUID().uuidString
                let name = block["name"] as? String ?? ""
                let input = block["input"] ?? [:]
                let arguments: String
                if let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]),
                   let json = String(data: data, encoding: .utf8) {
                    arguments = json
                } else {
                    arguments = "{}"
                }
                toolCalls.append([
                    "id": id,
                    "type": "function",
                    "function": [
                        "name": name,
                        "arguments": arguments,
                    ] as [String: Any],
                ])
            default:
                break
            }
        }

        var message: [String: Any] = ["role": "assistant"]
        let joined = textParts.joined()
        message["content"] = joined.isEmpty ? NSNull() : joined
        if !toolCalls.isEmpty {
            message["tool_calls"] = toolCalls
        }
        return message
    }

    private static func convertUser(_ blocks: [[String: Any]]) -> [[String: Any]] {
        var result: [[String: Any]] = []
        var userContent: [Any] = []
        var hasMultimodal = false

        for block in blocks {
            guard let type = block["type"] as? String else { continue }
            switch type {
            case "tool_result":
                let toolUseId = block["tool_use_id"] as? String ?? ""
                let content = stringifyToolResultContent(block["content"])
                result.append([
                    "role": "tool",
                    "tool_call_id": toolUseId,
                    "content": content,
                ])
            case "text":
                if let text = block["text"] as? String {
                    userContent.append(["type": "text", "text": text])
                }
            case "image":
                if let source = block["source"] as? [String: Any],
                   let mediaType = source["media_type"] as? String,
                   let data = source["data"] as? String {
                    hasMultimodal = true
                    userContent.append([
                        "type": "image_url",
                        "image_url": [
                            "url": "data:\(mediaType);base64,\(data)",
                        ],
                    ] as [String: Any])
                }
            default:
                break
            }
        }

        guard !userContent.isEmpty else { return result }

        if !hasMultimodal, userContent.count == 1,
           let only = userContent.first as? [String: Any],
           only["type"] as? String == "text",
           let text = only["text"] as? String {
            result.append(["role": "user", "content": text])
        } else {
            result.append(["role": "user", "content": userContent])
        }
        return result
    }

    private static func stringifyToolResultContent(_ content: Any?) -> String {
        if let text = content as? String { return text }
        guard let blocks = content as? [[String: Any]] else { return "" }
        var parts: [String] = []
        for block in blocks {
            if let text = block["text"] as? String {
                parts.append(text)
            } else if let data = try? JSONSerialization.data(withJSONObject: block, options: [.sortedKeys]),
                      let json = String(data: data, encoding: .utf8) {
                parts.append(json)
            }
        }
        return parts.joined(separator: "\n")
    }

    static func normalizeBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var normalized = trimmed
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        if normalized.hasSuffix("/chat/completions") {
            normalized = String(normalized.dropLast("/chat/completions".count))
            while normalized.hasSuffix("/") { normalized.removeLast() }
        }
        if !normalized.hasSuffix("/v1") {
            // Accept host:port bare roots by appending /v1 when caller omitted it.
            if let url = URL(string: normalized), url.path.isEmpty || url.path == "/" {
                normalized += "/v1"
            }
        }
        return URL(string: normalized)
    }

    static func chatCompletionsURL(baseURL: URL) -> URL {
        baseURL.appendingPathComponent("chat/completions")
    }
}

// MARK: - SSE parser (OpenAI chat completions → AnthropicStreamEvent)

enum OpenAICompatibleSSE {
    static func parse(
        bytes: URLSession.AsyncBytes,
        continuation: AsyncThrowingStream<AnthropicStreamEvent, Error>.Continuation
    ) async throws {
        var pendingTools: [Int: (id: String, name: String, arguments: String)] = [:]
        var emittedStop = false

        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let payload = trimmed.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" {
                flushTools(pendingTools, into: continuation)
                pendingTools.removeAll()
                if !emittedStop {
                    continuation.yield(.messageStop(stopReason: .endTurn))
                    emittedStop = true
                }
                continue
            }
            guard let data = payload.data(using: .utf8),
                  let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            if let error = event["error"] as? [String: Any] {
                let message = (error["message"] as? String) ?? "Unknown provider error"
                continuation.finish(throwing: CustomClientError.streamError(message))
                return
            }

            guard let choices = event["choices"] as? [[String: Any]],
                  let choice = choices.first
            else { continue }

            if let delta = choice["delta"] as? [String: Any] {
                if let content = delta["content"] as? String, !content.isEmpty {
                    continuation.yield(.textDelta(content))
                }
                // Some local servers stream reasoning separately; ignore for agent loop.
                if let toolCalls = delta["tool_calls"] as? [[String: Any]] {
                    for call in toolCalls {
                        let index = call["index"] as? Int ?? 0
                        var acc = pendingTools[index] ?? (id: "", name: "", arguments: "")
                        if let id = call["id"] as? String, !id.isEmpty { acc.id = id }
                        if let function = call["function"] as? [String: Any] {
                            if let name = function["name"] as? String, !name.isEmpty {
                                acc.name = name
                            }
                            if let args = function["arguments"] as? String {
                                acc.arguments += args
                            }
                        }
                        if acc.id.isEmpty { acc.id = "call_\(index)" }
                        pendingTools[index] = acc
                    }
                }
            }

            if let finish = choice["finish_reason"] as? String, !finish.isEmpty, finish != "null" {
                flushTools(pendingTools, into: continuation)
                pendingTools.removeAll()
                let stop: AnthropicStopReason
                switch finish {
                case "tool_calls", "function_call":
                    stop = .toolUse
                case "length":
                    stop = .maxTokens
                case "content_filter":
                    stop = .refusal
                default:
                    stop = .endTurn
                }
                continuation.yield(.messageStop(stopReason: stop))
                emittedStop = true
            }
        }

        let hadTools = !pendingTools.isEmpty
        flushTools(pendingTools, into: continuation)
        if !emittedStop {
            continuation.yield(.messageStop(stopReason: hadTools ? .toolUse : .endTurn))
        }
    }

    private static func flushTools(
        _ pending: [Int: (id: String, name: String, arguments: String)],
        into continuation: AsyncThrowingStream<AnthropicStreamEvent, Error>.Continuation
    ) {
        for index in pending.keys.sorted() {
            guard let tool = pending[index], !tool.name.isEmpty else { continue }
            let json = tool.arguments.isEmpty ? "{}" : tool.arguments
            continuation.yield(.toolUseComplete(id: tool.id, name: tool.name, inputJSON: json))
        }
    }
}
