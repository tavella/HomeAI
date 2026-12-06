import XCTest
import SwiftData
@testable import HomeAI

@MainActor
final class MCPClientManagerTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    
    override func setUpWithError() throws {
        let schema = Schema([
            Conversation.self,
            ChatMessage.self,
            MessageAttachment.self,
            HostPreset.self,
            MCPServerConfig.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [config])
        context = ModelContext(container)
    }
    
    override func tearDownWithError() throws {
        MockURLProtocol.requestHandler = nil
        MCPClientManager.shared.sessionConfigurationProvider = nil
        container = nil
        context = nil
    }
    
    // MARK: - Model & Keychain Tests
    
    func testMCPServerConfigDefaultsAndToolTogglePersistence() throws {
        let server = MCPServerConfig(
            name: "Remote Storage MCP",
            endpointURLString: "https://192.168.1.50:8443/mcp",
            isEnabled: true,
            allowSelfSignedTLS: true
        )
        context.insert(server)
        try context.save()
        
        XCTAssertEqual(server.name, "Remote Storage MCP")
        XCTAssertEqual(server.endpointURL?.absoluteString, "https://192.168.1.50:8443/mcp")
        XCTAssertTrue(server.isEnabled)
        XCTAssertTrue(server.allowSelfSignedTLS)
        XCTAssertTrue(server.disabledToolNames.isEmpty)
        XCTAssertTrue(server.isToolEnabled("list_shares"))
        
        server.setToolEnabled(false, toolName: "list_shares")
        server.setToolEnabled(false, toolName: "list_shares") // No duplicate entry
        XCTAssertEqual(server.disabledToolNames, ["list_shares"])
        XCTAssertFalse(server.isToolEnabled("list_shares"))
        
        server.setToolEnabled(true, toolName: "list_shares")
        XCTAssertTrue(server.disabledToolNames.isEmpty)
        XCTAssertTrue(server.isToolEnabled("list_shares"))
    }
    
    func testKeychainBearerTokenStorageKeyedByServerUUID() async throws {
        let serverID = UUID()
        defer {
            Task { try? await KeychainManager.shared.deleteMCPBearerToken(for: serverID) }
        }
        
        let account = await KeychainManager.shared.mcpBearerTokenAccount(for: serverID)
        XCTAssertEqual(account, serverID.uuidString)
        
        try await KeychainManager.shared.saveMCPBearerToken("  mcp-secret-token-123  ", for: serverID)
        let fetched = await KeychainManager.shared.getMCPBearerToken(for: serverID)
        XCTAssertEqual(fetched, "mcp-secret-token-123")
        
        try await KeychainManager.shared.deleteMCPBearerToken(for: serverID)
        let deleted = await KeychainManager.shared.getMCPBearerToken(for: serverID)
        XCTAssertNil(deleted)
    }
    
    // MARK: - Session Configuration & TLS Protocol Tests
    
    func testMakeSessionConfigurationInjectsBearerTokenAndPerServerTLSProtocol() {
        let httpsURL = URL(string: "https://192.168.1.99:8443/mcp")!
        let httpURL = URL(string: "http://192.168.1.99:8442/mcp")!
        defer {
            MCPSelfSignedTLSURLProtocol.unregisterTrustedEndpoint(httpsURL)
        }
        
        let tlsConfig = MCPClientManager.makeSessionConfiguration(
            endpointURL: httpsURL,
            bearerToken: "nas-token",
            allowSelfSignedTLS: true
        )
        XCTAssertEqual(tlsConfig.httpAdditionalHeaders?["Authorization"] as? String, "Bearer nas-token")
        XCTAssertTrue(tlsConfig.protocolClasses?.contains(where: { $0 == MCPSelfSignedTLSURLProtocol.self }) == true)
        XCTAssertTrue(MCPSelfSignedTLSURLProtocol.isTrusted(url: httpsURL))
        
        let plainHttpConfig = MCPClientManager.makeSessionConfiguration(
            endpointURL: httpURL,
            bearerToken: "nas-token",
            allowSelfSignedTLS: true
        )
        XCTAssertEqual(plainHttpConfig.httpAdditionalHeaders?["Authorization"] as? String, "Bearer nas-token")
        XCTAssertFalse(plainHttpConfig.protocolClasses?.contains(where: { $0 == MCPSelfSignedTLSURLProtocol.self }) == true)
        
        let strictHttpsConfig = MCPClientManager.makeSessionConfiguration(
            endpointURL: httpsURL,
            bearerToken: nil,
            allowSelfSignedTLS: false
        )
        XCTAssertNil(strictHttpsConfig.httpAdditionalHeaders?["Authorization"])
        XCTAssertFalse(strictHttpsConfig.protocolClasses?.contains(where: { $0 == MCPSelfSignedTLSURLProtocol.self }) == true)
    }
    
    // MARK: - Streamable HTTP MCP Client End-to-End Mock Tests
    
    func testConnectListToolsPrepareOpenAIToolsAndExecuteToolCall() async throws {
        let serverID = UUID()
        let endpointURL = URL(string: "http://192.168.1.250:8442/mcp")!
        let expectedToken = "mcp-bearer-xyz"
        try await KeychainManager.shared.saveMCPBearerToken(expectedToken, for: serverID)
        
        let captureLock = NSLock()
        var capturedAuthHeaders: [(method: String, auth: String?)] = []
        var capturedToolCallRequestArgs: [String: Any]?
        
        MCPClientManager.shared.sessionConfigurationProvider = { url, token, allowTLS in
            let config = MCPClientManager.makeSessionConfiguration(
                endpointURL: url,
                bearerToken: token,
                allowSelfSignedTLS: allowTLS
            )
            config.protocolClasses = [MockURLProtocol.self]
            return config
        }
        
        MockURLProtocol.requestHandler = { request in
            let auth = request.value(forHTTPHeaderField: "Authorization")
            let methodName = request.httpMethod ?? "GET"
            captureLock.lock()
            capturedAuthHeaders.append((method: methodName, auth: auth))
            captureLock.unlock()
            
            if methodName == "GET" {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 405,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (response, nil)
            }
            
            let bodyData = Self.readBody(from: request)
            let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
            let rpcMethod = json["method"] as? String ?? ""
            let rpcId = json["id"]
            
            let headers = [
                "Content-Type": "application/json",
                "MCP-Session-Id": "mcp-session-1"
            ]
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: headers)!
            
            switch rpcMethod {
            case "initialize":
                let payload: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": rpcId ?? 1,
                    "result": [
                        "protocolVersion": "2025-11-25",
                        "capabilities": ["tools": ["listChanged": false]],
                        "serverInfo": ["name": "Remote-MCP", "version": "1.0.0"]
                    ]
                ]
                return (response, try JSONSerialization.data(withJSONObject: payload))
                
            case "notifications/initialized":
                let accepted = HTTPURLResponse(url: request.url!, statusCode: 202, httpVersion: nil, headerFields: headers)!
                return (accepted, nil)
                
            case "tools/list":
                let payload: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": rpcId ?? 2,
                    "result": [
                        "tools": [
                            [
                                "name": "list_shares",
                                "description": "List shared folders on the Remote Storage MCP",
                                "inputSchema": [
                                    "type": "object",
                                    "properties": [
                                        "volume": ["type": "string", "description": "Optional volume filter"]
                                    ]
                                ]
                            ],
                            [
                                "name": "system_reboot",
                                "description": "Reboot the NAS",
                                "inputSchema": [
                                    "type": "object",
                                    "properties": [:]
                                ]
                            ]
                        ]
                    ]
                ]
                return (response, try JSONSerialization.data(withJSONObject: payload))
                
            case "tools/call":
                let params = json["params"] as? [String: Any]
                captureLock.lock()
                capturedToolCallRequestArgs = params?["arguments"] as? [String: Any]
                captureLock.unlock()
                let payload: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": rpcId ?? 3,
                    "result": [
                        "content": [
                            ["type": "text", "text": "{\"shares\":[\"Multimedia\",\"Backups\"]}"]
                        ],
                        "isError": false
                    ]
                ]
                return (response, try JSONSerialization.data(withJSONObject: payload))
                
            default:
                let errPayload: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": rpcId ?? 0,
                    "error": ["code": -32601, "message": "Method not found: \(rpcMethod)"]
                ]
                return (response, try JSONSerialization.data(withJSONObject: errPayload))
            }
        }
        
        let snapshot = MCPServerSnapshot(
            id: serverID,
            name: "Remote Storage MCP",
            endpointURLString: endpointURL.absoluteString,
            isEnabled: true,
            allowSelfSignedTLS: false,
            disabledToolNames: ["system_reboot"]
        )
        
        let discovered = try await MCPClientManager.shared.testConnection(for: snapshot)
        XCTAssertEqual(discovered.count, 2)
        XCTAssertEqual(MCPClientManager.shared.connectionStates[serverID], .connected(toolCount: 2))
        
        // Verify Bearer token was sent on POST (and GET if initiated)
        captureLock.lock()
        let headersSnapshot = capturedAuthHeaders
        captureLock.unlock()
        XCTAssertFalse(headersSnapshot.isEmpty)
        XCTAssertTrue(headersSnapshot.allSatisfy { $0.auth == "Bearer \(expectedToken)" })
        
        // Prepare OpenAI tools (must exclude disabled "system_reboot")
        let openAITools = await MCPClientManager.shared.prepareOpenAITools(for: [snapshot])
        XCTAssertEqual(openAITools.count, 1)
        let fn = openAITools.first?["function"] as? [String: Any]
        let exposedName = fn?["name"] as? String ?? ""
        XCTAssertEqual(exposedName, MCPClientManager.exposedToolName(serverID: serverID, rawToolName: "list_shares"))
        
        // Execute tool call via exposed namespaced name
        let execResult = await MCPClientManager.shared.executeToolCall(
            exposedName: exposedName,
            argumentsJSON: "{\"volume\":\"DataVol1\"}",
            enabledServers: [snapshot]
        )
        
        XCTAssertFalse(execResult.isError)
        XCTAssertEqual(execResult.rawToolName, "list_shares")
        XCTAssertEqual(execResult.serverName, "Remote Storage MCP")
        XCTAssertTrue(execResult.output.contains("Multimedia"))
        captureLock.lock()
        let argsSnapshot = capturedToolCallRequestArgs
        captureLock.unlock()
        XCTAssertEqual(argsSnapshot?["volume"] as? String, "DataVol1")
        
        await MCPClientManager.shared.disconnect(serverID: serverID)
        try? await KeychainManager.shared.deleteMCPBearerToken(for: serverID)
    }
    
    // MARK: - OpenAI SSE Tool Call Reassembly & Payload Formatting Tests
    
    func testHomeAIClientReassemblesStreamedToolCallsAndFormatsToolMessages() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        
        var capturedBodyJSON: [String: Any]?
        
        MockURLProtocol.requestHandler = { request in
            let bodyData = Self.readBody(from: request)
            capturedBodyJSON = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let sse = """
            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_abc","type":"function","function":{"name":"mcp_12345678__list_shares","arguments":""}}]}}]}

            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\\"vol"}}]}}]}

            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"ume\\":\\"Main\\"}"}}]}}]}

            data: [DONE]

            """.data(using: .utf8)!
            return (response, sse)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:8000/v1")!,
            session: mockSession
        )
        
        let priorUser = ChatMessage(role: .user, content: "Check NAS shares")
        let priorAssistantToolCall = ChatMessage(
            role: .assistant,
            content: "",
            toolCallsJson: "[{\"id\":\"call_prev\",\"type\":\"function\",\"function\":{\"name\":\"mcp_12345678__ping\",\"arguments\":\"{}\"}}]"
        )
        let priorToolResult = ChatMessage(
            role: .tool,
            content: "{\"ok\":true}",
            toolCallId: "call_prev",
            name: "mcp_12345678__ping"
        )
        let followUpUser = ChatMessage(role: .user, content: "Now list shares on Main")
        
        let mcpTools: [[String: Any]] = [[
            "type": "function",
            "function": [
                "name": "mcp_12345678__list_shares",
                "description": "List shares",
                "parameters": ["type": "object", "properties": [:]]
            ]
        ]]
        
        var events: [SSEStreamEvent] = []
        let stream = client.streamChatEvents(
            messages: [priorUser, priorAssistantToolCall, priorToolResult, followUpUser],
            systemPrompt: "You are HomeAI.",
            model: "qwen-test",
            additionalTools: mcpTools
        )
        for try await event in stream {
            events.append(event)
        }
        
        XCTAssertEqual(events, [
            .toolCall(name: "mcp_12345678__list_shares", arguments: "{\"volume\":\"Main\"}", id: "call_abc")
        ])
        
        // Verify sent request included tools and preserved assistant tool_calls + role:"tool" tool_call_id
        XCTAssertNotNil(capturedBodyJSON?["tools"])
        let sentStreamOptions = capturedBodyJSON?["stream_options"] as? [String: Any]
        XCTAssertEqual(sentStreamOptions?["include_usage"] as? Bool, true)
        let sentMessages = capturedBodyJSON?["messages"] as? [[String: Any]] ?? []
        let sentAssistant = sentMessages.first(where: { ($0["role"] as? String) == "assistant" })
        XCTAssertNotNil(sentAssistant?["tool_calls"])
        let sentTool = sentMessages.first(where: { ($0["role"] as? String) == "tool" })
        XCTAssertEqual(sentTool?["tool_call_id"] as? String, "call_prev")
        XCTAssertEqual(sentTool?["content"] as? String, "{\"ok\":true}")
    }
    
    func testSSEUsageChunkWithEmptyChoicesParsesAndEmitsUsageEvent() async throws {
        let usageLine = #"data: {"id":"chatcmpl-usage","choices":[],"usage":{"prompt_tokens":42,"completion_tokens":19,"total_tokens":61}}"#
        let parsedEvent = SSEParser.parseEvent(from: usageLine)
        XCTAssertEqual(parsedEvent, .usage(promptTokens: 42, completionTokens: 19, totalTokens: 61))
        
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: config)
        
        var capturedBodyJSON: [String: Any]?
        MockURLProtocol.requestHandler = { request in
            let bodyData = Self.readBody(from: request)
            capturedBodyJSON = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
            
            let ssePayload = """
            data: {"id":"chunk-1","choices":[{"delta":{"content":"Hello"}}]}
            
            data: {"id":"chunk-2","choices":[{"delta":{"content":" world"}}]}
            
            data: {"id":"chunk-usage","choices":[],"usage":{"prompt_tokens":12,"completion_tokens":7,"total_tokens":19}}
            
            data: [DONE]
            
            """
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            return (response, ssePayload.data(using: .utf8)!)
        }
        defer { MockURLProtocol.requestHandler = nil }
        
        let client = HomeAIClient(baseURL: URL(string: "http://127.0.0.1:8000/v1")!, apiKey: "", session: session)
        let userMsg = ChatMessage(role: .user, content: "Hi")
        var events: [SSEStreamEvent] = []
        for try await event in client.streamChatEvents(
            messages: [userMsg],
            systemPrompt: "You are HomeAI.",
            model: "qwen-test"
        ) {
            events.append(event)
        }
        
        let streamOptions = capturedBodyJSON?["stream_options"] as? [String: Any]
        XCTAssertEqual(streamOptions?["include_usage"] as? Bool, true)
        XCTAssertEqual(events, [
            .content("Hello"),
            .content(" world"),
            .usage(promptTokens: 12, completionTokens: 7, totalTokens: 19)
        ])
    }
    
    func testChatMessageEffectiveTokenCountFallbackAndStoredPriority() {
        let withStored = ChatMessage(role: .assistant, content: "Short", tokenCount: 88)
        XCTAssertEqual(withStored.effectiveTokenCount, 88)
        
        let legacyTextOnly = ChatMessage(role: .user, content: "Please summarize the Remote Storage MCP health status.")
        XCTAssertNil(legacyTextOnly.tokenCount)
        XCTAssertGreaterThan(legacyTextOnly.effectiveTokenCount, 0)
        
        let legacyImage = ChatMessage(role: .user, content: "What is in this photo?", imageData: Data([0x01, 0x02]))
        XCTAssertGreaterThan(legacyImage.effectiveTokenCount, 1000)
    }
    
    private static func readBody(from request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else {
                break
            }
        }
        return data
    }
}
