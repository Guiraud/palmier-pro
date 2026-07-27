import Foundation
import Testing
@testable import PalmierPro

@Suite("OpenAI compatible bridge")
struct OpenAICompatibleBridgeTests {

    @Test func normalizeBaseURLAppendsV1ForBareHost() {
        let url = OpenAICompatibleRequestBody.normalizeBaseURL("http://192.168.1.191:11434")
        #expect(url?.absoluteString == "http://192.168.1.191:11434/v1")
    }

    @Test func normalizeBaseURLKeepsExistingV1() {
        let url = OpenAICompatibleRequestBody.normalizeBaseURL("http://192.168.1.191:11434/v1/")
        #expect(url?.absoluteString == "http://192.168.1.191:11434/v1")
    }

    @Test func normalizeBaseURLStripsChatCompletionsSuffix() {
        let url = OpenAICompatibleRequestBody.normalizeBaseURL(
            "http://127.0.0.1:1234/v1/chat/completions"
        )
        #expect(url?.absoluteString == "http://127.0.0.1:1234/v1")
    }

    @Test func chatCompletionsURLAppendsPath() throws {
        let base = try #require(OpenAICompatibleRequestBody.normalizeBaseURL("http://127.0.0.1:11434/v1"))
        let endpoint = OpenAICompatibleRequestBody.chatCompletionsURL(baseURL: base)
        #expect(endpoint.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
    }

    @Test func convertAssistantToolUseToOpenAIToolCalls() throws {
        let message = AnthropicMessage(
            role: .assistant,
            content: [
                ["type": "text", "text": "Working"],
                [
                    "type": "tool_use",
                    "id": "tool_1",
                    "name": "get_timeline",
                    "input": ["captionDetail": false] as [String: Any],
                ],
            ]
        )
        let converted = OpenAICompatibleRequestBody.convert(message)
        #expect(converted.count == 1)
        let body = try #require(converted.first)
        #expect(body["role"] as? String == "assistant")
        #expect(body["content"] as? String == "Working")
        let toolCalls = try #require(body["tool_calls"] as? [[String: Any]])
        #expect(toolCalls.count == 1)
        #expect(toolCalls[0]["id"] as? String == "tool_1")
        let function = try #require(toolCalls[0]["function"] as? [String: Any])
        #expect(function["name"] as? String == "get_timeline")
        #expect((function["arguments"] as? String)?.contains("captionDetail") == true)
    }

    @Test func convertUserToolResultsToOpenAIToolMessages() throws {
        let message = AnthropicMessage(
            role: .user,
            content: [
                [
                    "type": "tool_result",
                    "tool_use_id": "tool_1",
                    "content": [["type": "text", "text": #"{"ok":true}"#]],
                    "is_error": false,
                ],
                ["type": "text", "text": "continue"],
            ]
        )
        let converted = OpenAICompatibleRequestBody.convert(message)
        #expect(converted.count == 2)
        #expect(converted[0]["role"] as? String == "tool")
        #expect(converted[0]["tool_call_id"] as? String == "tool_1")
        #expect(converted[0]["content"] as? String == #"{"ok":true}"#)
        #expect(converted[1]["role"] as? String == "user")
        #expect(converted[1]["content"] as? String == "continue")
    }

    @Test func buildIncludesSystemToolsAndStreamFlag() throws {
        let body = OpenAICompatibleRequestBody.build(
            model: "qwen3.5:35b",
            maxTokens: 1024,
            system: "You are helpful.",
            tools: [
                AnthropicToolSchema(
                    name: "get_timeline",
                    description: "Read timeline",
                    inputSchema: ["type": "object", "properties": [:] as [String: Any]]
                )
            ],
            messages: [
                AnthropicMessage(role: .user, content: [["type": "text", "text": "hi"]])
            ]
        )
        #expect(body["model"] as? String == "qwen3.5:35b")
        #expect(body["stream"] as? Bool == true)
        #expect(body["max_tokens"] as? Int == 1024)
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.first?["role"] as? String == "system")
        let tools = try #require(body["tools"] as? [[String: Any]])
        #expect(tools.count == 1)
        #expect(tools[0]["type"] as? String == "function")
    }

    @Test func customSettingsConfiguredRequiresURLAndModel() {
        let previousProvider = CustomAgentSettings.provider
        let previousURL = CustomAgentSettings.baseURLString
        let previousModel = CustomAgentSettings.model
        defer {
            CustomAgentSettings.provider = previousProvider
            CustomAgentSettings.baseURLString = previousURL
            CustomAgentSettings.model = previousModel
        }

        CustomAgentSettings.baseURLString = "http://192.168.1.191:11434/v1"
        CustomAgentSettings.model = ""
        #expect(!CustomAgentSettings.isConfigured)

        CustomAgentSettings.model = "qwen3.5:35b"
        #expect(CustomAgentSettings.isConfigured)
    }
}
