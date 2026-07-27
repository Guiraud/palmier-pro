import Foundation

extension Notification.Name {
    static let customAgentSettingsChanged = Notification.Name("customAgentSettingsChanged")
}

enum AgentProvider: String, CaseIterable, Identifiable, Sendable {
    case anthropic
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .anthropic: "Anthropic"
        case .custom: "Custom"
        }
    }
}

enum CustomAgentSettings {
    private static let providerKey = "agentProvider"
    private static let baseURLKey = "agentCustomBaseURL"
    private static let modelKey = "agentCustomModel"

    static var provider: AgentProvider {
        get {
            if let raw = UserDefaults.standard.string(forKey: providerKey),
               let value = AgentProvider(rawValue: raw) {
                return value
            }
            return .anthropic
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: providerKey)
            NotificationCenter.default.post(name: .customAgentSettingsChanged, object: nil)
        }
    }

    static var baseURLString: String {
        get { UserDefaults.standard.string(forKey: baseURLKey) ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: baseURLKey)
            NotificationCenter.default.post(name: .customAgentSettingsChanged, object: nil)
        }
    }

    static var model: String {
        get { UserDefaults.standard.string(forKey: modelKey) ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: modelKey)
            NotificationCenter.default.post(name: .customAgentSettingsChanged, object: nil)
        }
    }

    static var isConfigured: Bool {
        OpenAICompatibleRequestBody.normalizeBaseURL(baseURLString) != nil
            && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum CustomKeychain {
    private static let account = "custom-api-key"

    static func save(_ key: String) {
        KeychainStore.save(key, account: account)
        NotificationCenter.default.post(name: .customAgentSettingsChanged, object: nil)
    }

    static func load() -> String? {
        #if DEBUG
        if let env = ProcessInfo.processInfo.environment["CUSTOM_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !env.isEmpty {
            return env
        }
        #endif
        return KeychainStore.load(account: account)
    }

    static func delete() {
        KeychainStore.delete(account: account)
        NotificationCenter.default.post(name: .customAgentSettingsChanged, object: nil)
    }
}

enum CustomClientError: LocalizedError {
    case missingConfiguration
    case invalidBaseURL(String)
    case httpError(status: Int, body: String)
    case streamError(String)

    var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            "Custom provider needs a base URL and model."
        case .invalidBaseURL(let value):
            "Invalid custom base URL: \(value)"
        case .httpError(let status, let body):
            "Custom provider error (\(status)): \(body.prefix(500))"
        case .streamError(let message):
            "Stream error: \(message)"
        }
    }
}

struct CustomClient: AgentClient {
    let baseURL: URL
    let model: String
    let apiKey: String?
    var maxTokens: Int = 8192

    func stream(
        system: String,
        tools: [AnthropicToolSchema],
        messages: [AnthropicMessage]
    ) -> AsyncThrowingStream<AnthropicStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(system: system, tools: tools, messages: messages, continuation: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(
        system: String,
        tools: [AnthropicToolSchema],
        messages: [AnthropicMessage],
        continuation: AsyncThrowingStream<AnthropicStreamEvent, Error>.Continuation
    ) async throws {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else { throw CustomClientError.missingConfiguration }

        var request = URLRequest(url: OpenAICompatibleRequestBody.chatCompletionsURL(baseURL: baseURL))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("text/event-stream", forHTTPHeaderField: "accept")
        if let apiKey, !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(
            withJSONObject: OpenAICompatibleRequestBody.build(
                model: trimmedModel,
                maxTokens: maxTokens,
                system: system,
                tools: tools,
                messages: messages
            ),
            options: [.sortedKeys]
        )

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            var body = ""
            for try await line in bytes.lines { body += line + "\n" }
            throw CustomClientError.httpError(status: http.statusCode, body: body)
        }

        try await OpenAICompatibleSSE.parse(bytes: bytes, continuation: continuation)
    }
}
