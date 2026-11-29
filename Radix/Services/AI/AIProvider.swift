import Foundation

/// AI providers that can explain what a scanned folder contains.
///
/// DeepSeek, Z.ai, and Ollama speak the OpenAI chat-completions protocol;
/// Anthropic uses its own Messages API. Ollama runs locally and needs no key.
nonisolated enum AIProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case deepSeek
    case zai
    case anthropic
    case ollama

    var id: String { rawValue }

    /// Brand name shown in pickers. Not localized: product names stay verbatim.
    var displayName: String {
        switch self {
        case .deepSeek: "DeepSeek"
        case .zai: "Z.ai (GLM)"
        case .anthropic: "Anthropic (Claude)"
        case .ollama: "Ollama"
        }
    }

    var isLocal: Bool { self == .ollama }

    var requiresAPIKey: Bool { self != .ollama }

    var usesOpenAIProtocol: Bool { self != .anthropic }

    var defaultBaseURL: URL {
        switch self {
        case .deepSeek: URL(string: "https://api.deepseek.com/v1")!
        // The GLM Coding Plan endpoint. Pay-as-you-go keys use /api/paas/v4.
        case .zai: URL(string: "https://api.z.ai/api/coding/paas/v4")!
        case .anthropic: URL(string: "https://api.anthropic.com")!
        case .ollama: URL(string: "http://localhost:11434/v1")!
        }
    }

    var defaultModel: String {
        switch self {
        case .deepSeek: "deepseek-chat"
        case .zai: "glm-4.6"
        case .anthropic: "claude-sonnet-4-5"
        case .ollama: ""
        }
    }

    /// Well-known model identifiers offered as suggestions. Ollama models are
    /// discovered dynamically from the local server instead.
    var suggestedModels: [String] {
        switch self {
        case .deepSeek: ["deepseek-chat", "deepseek-reasoner"]
        case .zai: ["glm-4.6", "glm-4.5", "glm-4.5-air", "glm-4-flash"]
        case .anthropic: ["claude-sonnet-4-5", "claude-opus-4-1", "claude-haiku-4-5"]
        case .ollama: []
        }
    }
}

/// A fully resolved provider configuration ready for a request.
nonisolated struct AIProviderConfiguration: Sendable, Equatable {
    var provider: AIProvider
    var model: String
    var baseURL: URL
    var apiKey: String

    init(provider: AIProvider, model: String, baseURL: URL, apiKey: String) {
        self.provider = provider
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = baseURL
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The single readiness invariant shared by the UI and the chat client.
    var validationError: AIChatError? {
        if model.isEmpty { return .missingModel }
        if provider.requiresAPIKey && apiKey.isEmpty { return .missingAPIKey }
        guard let scheme = baseURL.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              baseURL.host != nil else { return .invalidBaseURL }
        return nil
    }

    var isReady: Bool { validationError == nil }
}
