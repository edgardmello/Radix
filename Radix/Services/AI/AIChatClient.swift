import Foundation

/// Network seam so tests can replay canned provider responses.
nonisolated protocol AITransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

nonisolated struct URLSessionAITransport: AITransport {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

/// Errors surfaced to the folder-insights UI. Descriptions are localized.
nonisolated enum AIChatError: Error, Equatable, LocalizedError {
    case missingAPIKey
    case missingModel
    case invalidBaseURL
    case invalidResponse
    case authenticationFailed
    case rateLimited
    case modelNotFound
    case server(status: Int, message: String?)
    case transport(String)
    case emptyCompletion
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            String(localized: "No API key is configured for this provider. Add one in Settings ▸ AI.")
        case .missingModel:
            String(localized: "No model is selected. Choose a model in Settings ▸ AI.")
        case .invalidBaseURL:
            String(localized: "The base URL is invalid. Check it in Settings ▸ AI.")
        case .invalidResponse:
            String(localized: "The AI provider returned an unreadable response.")
        case .authenticationFailed:
            String(localized: "The AI provider rejected the API key. Check the key in Settings ▸ AI.")
        case .rateLimited:
            String(localized: "The AI provider rate-limited the request. Wait a moment and try again.")
        case .modelNotFound:
            String(localized: "The model or endpoint was not found. Check the model name and base URL in Settings ▸ AI.")
        case .server(let status, let message):
            if let message, !message.isEmpty {
                String(format: String(localized: "The AI provider returned an error (%1$d): %2$@"), status, message)
            } else {
                String(format: String(localized: "The AI provider returned an error (%d)."), status)
            }
        case .transport(let detail):
            String(format: String(localized: "Could not reach the AI provider: %@"), detail)
        case .emptyCompletion:
            String(localized: "The AI provider returned an empty response. Try again or use a different model.")
        case .cancelled:
            String(localized: "The request was cancelled.")
        }
    }
}

/// Injectable chat-completion client. DeepSeek, Z.ai, and Ollama share the
/// OpenAI chat-completions protocol; Anthropic uses the Messages API.
nonisolated struct AIChatClient: AIChatCompleting, Sendable {
    static let requestTimeout: TimeInterval = 180
    static let maxOutputTokens = 2048

    let transport: AITransport

    init(transport: AITransport = URLSessionAITransport()) {
        self.transport = transport
    }

    func complete(configuration: AIProviderConfiguration, system: String, user: String) async throws -> String {
        let request: URLRequest
        if configuration.provider.usesOpenAIProtocol {
            request = try Self.makeOpenAIRequest(configuration: configuration, system: system, user: user)
        } else {
            request = try Self.makeAnthropicRequest(configuration: configuration, system: system, user: user)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw AIChatError.cancelled
        } catch let error as URLError where error.code == .timedOut {
            throw AIChatError.transport(String(localized: "The request timed out. Try again, or use a faster model."))
        } catch {
            throw AIChatError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else { throw AIChatError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message = Self.providerErrorMessage(from: data)
            switch http.statusCode {
            case 401, 403: throw AIChatError.authenticationFailed
            case 429: throw AIChatError.rateLimited
            case 404: throw AIChatError.modelNotFound
            default: throw AIChatError.server(status: http.statusCode, message: message)
            }
        }

        if configuration.provider.usesOpenAIProtocol {
            return try Self.parseOpenAIResponse(data)
        }
        return try Self.parseAnthropicResponse(data)
    }

    // MARK: - Request builders

    static func makeOpenAIRequest(configuration: AIProviderConfiguration, system: String, user: String) throws -> URLRequest {
        try validate(configuration)
        var request = URLRequest(url: configuration.baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if configuration.provider.requiresAPIKey {
            request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": configuration.model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
            "stream": false,
            "temperature": 0.4,
            "max_tokens": maxOutputTokens,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func makeAnthropicRequest(configuration: AIProviderConfiguration, system: String, user: String) throws -> URLRequest {
        try validate(configuration)
        var request = URLRequest(url: configuration.baseURL.appendingPathComponent("v1/messages"))
        request.httpMethod = "POST"
        request.timeoutInterval = requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(configuration.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": configuration.model,
            "system": system,
            "messages": [["role": "user", "content": user]],
            "max_tokens": maxOutputTokens,
            "temperature": 0.4,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func validate(_ configuration: AIProviderConfiguration) throws {
        if configuration.model.isEmpty { throw AIChatError.missingModel }
        if configuration.provider.requiresAPIKey && configuration.apiKey.isEmpty { throw AIChatError.missingAPIKey }
        guard let scheme = configuration.baseURL.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              configuration.baseURL.host != nil else { throw AIChatError.invalidBaseURL }
    }

    // MARK: - Response parsing

    static func parseOpenAIResponse(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIChatError.invalidResponse
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIChatError.emptyCompletion }
        return trimmed
    }

    static func parseAnthropicResponse(_ data: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = json["content"] as? [[String: Any]] else {
            throw AIChatError.invalidResponse
        }
        let text = blocks
            .filter { ($0["type"] as? String) == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AIChatError.emptyCompletion }
        return text
    }

    /// Extracts `error.message` (OpenAI/Z.ai/Anthropic) or a plain `message`.
    static func providerErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        if let error = json["error"] as? String { return error }
        return json["message"] as? String
    }

    // MARK: - Ollama discovery

    /// Lists installed models from the local Ollama server (`GET /api/tags`).
    static func ollamaModels(baseURL: URL, transport: AITransport = URLSessionAITransport()) async throws -> [String] {
        // baseURL ends in /v1 for the OpenAI-compatible API; tags lives at the root.
        let root = baseURL.deletingLastPathComponent()
        var request = URLRequest(url: root.appendingPathComponent("api/tags"))
        request.timeoutInterval = 10
        let (data, response) = try await transport.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else {
            throw AIChatError.invalidResponse
        }
        return models.compactMap { $0["name"] as? String }
    }
}

/// Completion seam used by the folder-insights model and settings test button.
nonisolated protocol AIChatCompleting: Sendable {
    func complete(configuration: AIProviderConfiguration, system: String, user: String) async throws -> String
}
