import Foundation
import Testing
@testable import RadixCore

/// Stub transport that records the request and replays a canned response.
private struct StubTransport: AITransport {
    let handler: @Sendable (URLRequest) throws -> (Data, URLResponse)

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try handler(request)
    }
}

private func httpResponse(url: URL, status: Int) -> URLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
}

private func readyConfiguration(_ provider: AIProvider = .deepSeek) -> AIProviderConfiguration {
    AIProviderConfiguration(
        provider: provider,
        model: provider.defaultModel.isEmpty ? "llama3.2" : provider.defaultModel,
        baseURL: provider.defaultBaseURL,
        apiKey: provider.requiresAPIKey ? "test-key" : ""
    )
}

@Suite struct AIProviderConfigurationTests {
    @Test func zaiDefaultsToCodingPlanEndpoint() {
        #expect(AIProvider.zai.defaultBaseURL.absoluteString == "https://api.z.ai/api/coding/paas/v4")
    }

    @Test func deepSeekDefaultsToOfficialAPI() {
        #expect(AIProvider.deepSeek.defaultBaseURL.absoluteString == "https://api.deepseek.com/v1")
    }

    @Test func ollamaNeedsNoKeyButNeedsAModel() {
        let noModel = AIProviderConfiguration(provider: .ollama, model: "", baseURL: AIProvider.ollama.defaultBaseURL, apiKey: "")
        #expect(!noModel.isReady)
        let withModel = AIProviderConfiguration(provider: .ollama, model: "llama3.2", baseURL: AIProvider.ollama.defaultBaseURL, apiKey: "")
        #expect(withModel.isReady)
    }

    @Test func remoteProvidersRequireAKey() {
        for provider in [AIProvider.deepSeek, .zai, .anthropic] {
            let config = AIProviderConfiguration(provider: provider, model: "m", baseURL: provider.defaultBaseURL, apiKey: "")
            #expect(!config.isReady)
        }
    }

    @Test func invalidBaseURLIsNotReady() {
        let config = AIProviderConfiguration(provider: .deepSeek, model: "m", baseURL: URL(string: "ftp://example.com")!, apiKey: "k")
        #expect(!config.isReady)
    }

    @Test func whitespaceIsTrimmed() {
        let config = AIProviderConfiguration(provider: .deepSeek, model: "  deepseek-chat \n", baseURL: AIProvider.deepSeek.defaultBaseURL, apiKey: "  sk-test-123  ")
        #expect(config.model == "deepseek-chat")
        #expect(config.apiKey == "sk-test-123")
        #expect(config.isReady)
    }
}

@Suite struct AIChatRequestTests {
    @Test func openAIRequestTargetsChatCompletionsWithBearerAuth() throws {
        let request = try AIChatClient.makeOpenAIRequest(configuration: readyConfiguration(), system: "sys", user: "usr")
        #expect(request.url?.absoluteString == "https://api.deepseek.com/v1/chat/completions")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "deepseek-chat")
        #expect(json["stream"] as? Bool == false)
        let messages = try #require(json["messages"] as? [[String: String]])
        #expect(messages == [["role": "system", "content": "sys"], ["role": "user", "content": "usr"]])
    }

    @Test func ollamaRequestOmitsAuthorization() throws {
        let request = try AIChatClient.makeOpenAIRequest(configuration: readyConfiguration(.ollama), system: "sys", user: "usr")
        #expect(request.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func anthropicRequestUsesMessagesAPIHeaders() throws {
        let request = try AIChatClient.makeAnthropicRequest(configuration: readyConfiguration(.anthropic), system: "sys", user: "usr")
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "claude-sonnet-4-5")
        #expect(json["system"] as? String == "sys")
        #expect((json["max_tokens"] as? Int) ?? 0 > 0)
        let messages = try #require(json["messages"] as? [[String: String]])
        #expect(messages == [["role": "user", "content": "usr"]])
    }

    @Test func unconfiguredProviderThrowsBeforeAnyRequest() {
        let config = AIProviderConfiguration(provider: .deepSeek, model: "deepseek-chat", baseURL: AIProvider.deepSeek.defaultBaseURL, apiKey: "")
        #expect(throws: AIChatError.missingAPIKey) {
            try AIChatClient.makeOpenAIRequest(configuration: config, system: "s", user: "u")
        }
    }
}

@Suite struct AIChatResponseTests {
    @Test func openAIParsingExtractsFirstChoiceContent() throws {
        let data = Data(#"{"choices":[{"message":{"role":"assistant","content":"Hello folder"}}]}"#.utf8)
        #expect(try AIChatClient.parseOpenAIResponse(data) == "Hello folder")
    }

    @Test func anthropicParsingJoinsTextBlocks() throws {
        let data = Data(#"{"content":[{"type":"text","text":"Part one. "},{"type":"tool_use","id":"x"},{"type":"text","text":"Part two."}]}"#.utf8)
        #expect(try AIChatClient.parseAnthropicResponse(data) == "Part one. Part two.")
    }

    @Test func emptyCompletionThrows() {
        let data = Data(#"{"choices":[{"message":{"role":"assistant","content":""}}]}"#.utf8)
        #expect(throws: AIChatError.emptyCompletion) {
            try AIChatClient.parseOpenAIResponse(data)
        }
    }

    @Test func malformedResponseThrows() {
        #expect(throws: AIChatError.invalidResponse) {
            try AIChatClient.parseOpenAIResponse(Data("not json".utf8))
        }
    }

    @Test func providerErrorMessageIsExtracted() {
        let data = Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)
        #expect(AIChatClient.providerErrorMessage(from: data) == "Invalid API key")
        let anthropic = Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8)
        #expect(AIChatClient.providerErrorMessage(from: anthropic) == "invalid x-api-key")
    }
}

@Suite struct AIChatClientFlowTests {
    @Test func successReturnsCompletionText() async throws {
        let transport = StubTransport { request in
            (Data(#"{"choices":[{"message":{"content":"Analysis text"}}]}"#.utf8),
             httpResponse(url: request.url!, status: 200))
        }
        let client = AIChatClient(transport: transport)
        let text = try await client.complete(configuration: readyConfiguration(), system: "s", user: "u")
        #expect(text == "Analysis text")
    }

    @Test func unauthorizedMapsToAuthenticationError() async {
        let transport = StubTransport { request in
            (Data(#"{"error":{"message":"Authentication Fails"}}"#.utf8),
             httpResponse(url: request.url!, status: 401))
        }
        let client = AIChatClient(transport: transport)
        await #expect(throws: AIChatError.authenticationFailed) {
            try await client.complete(configuration: readyConfiguration(), system: "s", user: "u")
        }
    }

    @Test func serverErrorSurfacesProviderMessage() async {
        let transport = StubTransport { request in
            (Data(#"{"error":{"message":"model not exist"}}"#.utf8),
             httpResponse(url: request.url!, status: 400))
        }
        let client = AIChatClient(transport: transport)
        await #expect(throws: AIChatError.server(status: 400, message: "model not exist")) {
            try await client.complete(configuration: readyConfiguration(), system: "s", user: "u")
        }
    }

    @Test func notFoundMapsToModelNotFound() async {
        let transport = StubTransport { request in
            (Data(), httpResponse(url: request.url!, status: 404))
        }
        let client = AIChatClient(transport: transport)
        await #expect(throws: AIChatError.modelNotFound) {
            try await client.complete(configuration: readyConfiguration(), system: "s", user: "u")
        }
    }

    @Test func rateLimitMapsToRateLimited() async {
        let transport = StubTransport { request in
            (Data(), httpResponse(url: request.url!, status: 429))
        }
        let client = AIChatClient(transport: transport)
        await #expect(throws: AIChatError.rateLimited) {
            try await client.complete(configuration: readyConfiguration(), system: "s", user: "u")
        }
    }

    @Test func anthropicProviderRoutesToMessagesAPI() async throws {
        let transport = StubTransport { request in
            #expect(request.url?.path == "/v1/messages")
            return (Data(#"{"content":[{"type":"text","text":"Claude says hi"}]}"#.utf8),
                    httpResponse(url: request.url!, status: 200))
        }
        let client = AIChatClient(transport: transport)
        let text = try await client.complete(configuration: readyConfiguration(.anthropic), system: "s", user: "u")
        #expect(text == "Claude says hi")
    }

    @Test func ollamaModelListingParsesTags() async throws {
        let transport = StubTransport { request in
            #expect(request.url?.absoluteString == "http://localhost:11434/api/tags")
            return (Data(#"{"models":[{"name":"llama3.2:latest"},{"name":"qwen2.5:7b"}]}"#.utf8),
                    httpResponse(url: request.url!, status: 200))
        }
        let models = try await AIChatClient.ollamaModels(baseURL: AIProvider.ollama.defaultBaseURL, transport: transport)
        #expect(models == ["llama3.2:latest", "qwen2.5:7b"])
    }
}
