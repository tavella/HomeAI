import XCTest
@testable import HomeAI

@MainActor
final class HomeAIClientTests: XCTestCase {
    private var mockSession: URLSession!
    
    override func setUp() {
        super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        mockSession = URLSession(configuration: configuration)
    }
    
    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        mockSession = nil
        super.tearDown()
    }
    
    func testHomeAIErrorDescriptions() {
        XCTAssertEqual(HomeAIError.invalidURL.errorDescription, "Invalid oMLX server URL configured.")
        XCTAssertTrue(HomeAIError.serverUnreachable("Timeout").errorDescription?.contains("Timeout") == true)
        XCTAssertTrue(HomeAIError.invalidResponse(500).errorDescription?.contains("500") == true)
        XCTAssertTrue(HomeAIError.parsingError("Malformed JSON").errorDescription?.contains("Malformed JSON") == true)
    }
    
    func testFetchModelsSuccessWithApiKey() async throws {
        var capturedAuthHeader: String?
        
        MockURLProtocol.requestHandler = { request in
            capturedAuthHeader = request.value(forHTTPHeaderField: "Authorization")
            
            if request.url?.path.contains("status") == true {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                let statusJson = "{\"models\": [{\"id\": \"qwen-2.5-7b\", \"loaded\": true}]}".data(using: .utf8)
                return (response, statusJson)
            }
            
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let modelsJson = """
            {
                "data": [
                    {
                        "id": "qwen-2.5-7b",
                        "display_name": "Qwen 2.5 7B Instruct",
                        "format": "mlx",
                        "architecture": "qwen2",
                        "size_bytes": 4500000000,
                        "max_context_length": 32768,
                        "loaded_instances": [{"id": "inst-1"}]
                    }
                ]
            }
            """.data(using: .utf8)
            return (response, modelsJson)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            apiKey: "secret-test-token",
            session: mockSession
        )
        
        let models = try await client.fetchModels()
        
        XCTAssertEqual(capturedAuthHeader, "Bearer secret-test-token")
        XCTAssertEqual(models.count, 1)
        XCTAssertEqual(models.first?.id, "qwen-2.5-7b")
        XCTAssertEqual(models.first?.displayName, "Qwen 2.5 7B Instruct")
        XCTAssertEqual(models.first?.isLoaded, true)
    }
    
    func testFetchModelsHTTPErrorThrowsInvalidResponse() async {
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 401,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, nil)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        do {
            _ = try await client.fetchModels()
            XCTFail("Should have thrown error on 401")
        } catch let error as HomeAIError {
            if case .invalidResponse(let code) = error {
                XCTAssertEqual(code, 401)
            } else {
                XCTFail("Expected invalidResponse error")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }
    
    func testFetchModelsInvalidJSONThrowsParsingError() async {
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, "invalid-json-data".data(using: .utf8))
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        do {
            _ = try await client.fetchModels()
            XCTFail("Should have thrown parsing error")
        } catch let error as HomeAIError {
            if case .parsingError = error {
                XCTAssertTrue(true)
            } else {
                XCTFail("Expected parsingError")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }
    
    func testDeleteModelSuccessAndFailure() async throws {
        var deleteEndpointCalled = false
        MockURLProtocol.requestHandler = { request in
            if request.httpMethod == "DELETE" {
                deleteEndpointCalled = true
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (response, nil)
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
            return (response, nil)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        try await client.deleteModel(modelId: "llama-3.2-3b")
        XCTAssertTrue(deleteEndpointCalled)
        
        // Failure scenario
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
            return (response, nil)
        }
        
        do {
            try await client.deleteModel(modelId: "nonexistent-model")
            XCTFail("Expected deleteModel to throw on 500")
        } catch let error as HomeAIError {
            if case .invalidResponse(let code) = error {
                XCTAssertEqual(code, 500)
            } else {
                XCTFail("Expected invalidResponse(500)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }
    
    func testFetchModelsStatusFormats() async throws {
        // Array format
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let json = "[{\"id\":\"model-alpha\",\"loaded\":true},{\"id\":\"model-beta\",\"loaded\":false}]".data(using: .utf8)
            return (response, json)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        let statusSet = try await client.fetchModelsStatus()
        XCTAssertTrue(statusSet.contains("model-alpha"))
        XCTAssertFalse(statusSet.contains("model-beta"))
    }
    
    func testStreamChatCompletionsYieldsTokensAndHandlesAttachments() async throws {
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let sseStreamData = """
            data: {"choices": [{"delta": {"content": "Hello"}}]}

            data: {"choices": [{"delta": {"content": " world!"}}]}

            data: [DONE]
            """.data(using: .utf8)
            return (response, sseStreamData)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            apiKey: "key-123",
            session: mockSession
        )
        
        let docAttachment = MessageAttachment(
            fileName: "notes.txt",
            attachmentType: .document,
            extractedText: "Some notes content"
        )
        let imgAttachment = MessageAttachment(
            fileName: "photo.jpg",
            attachmentType: .image,
            base64Data: "abc123base64"
        )
        
        let message = ChatMessage(
            role: .user,
            content: "What is in these files?",
            attachments: [docAttachment, imgAttachment]
        )
        
        let stream = client.streamChatCompletions(
            messages: [message],
            systemPrompt: "You are helpful.",
            model: "qwen-2.5-7b",
            webSearchContext: "Web search context: Tampa weather is 75F."
        )
        
        var receivedTokens: [String] = []
        for try await token in stream {
            receivedTokens.append(token)
        }
        
        XCTAssertEqual(receivedTokens, ["Hello", " world!"])
    }
    
    func testStreamChatCompletionsThrowsOnHTTPError() async {
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!
            return (response, nil)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        let stream = client.streamChatCompletions(
            messages: [ChatMessage(role: .user, content: "Hi")],
            systemPrompt: "",
            model: "qwen-2.5-7b"
        )
        
        do {
            for try await _ in stream {}
            XCTFail("Stream should have thrown error on HTTP 500")
        } catch let error as HomeAIError {
            if case .invalidResponse(let code) = error {
                XCTAssertEqual(code, 500)
            } else {
                XCTFail("Expected invalidResponse(500)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
    
    func testStreamChatCompletionsThrowsOnInvalidURLScheme() async {
        let client = HomeAIClient(
            baseURL: URL(string: "ftp://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        let stream = client.streamChatCompletions(
            messages: [],
            systemPrompt: "",
            model: "qwen-2.5-7b"
        )
        
        do {
            for try await _ in stream {}
            XCTFail("Stream should have thrown on invalid scheme")
        } catch let error as HomeAIError {
            if case .invalidURL = error {
                XCTAssertTrue(true)
            } else {
                XCTFail("Expected invalidURL error")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
    
    func testStreamChatCompletionsParsesErrorDetailsOnHTTP400() async {
        let errorJson = """
        {
            "error": {
                "message": "This model's maximum context length is 8192 tokens. However, your request resulted in 40584 tokens.",
                "type": "invalid_request_error",
                "code": "context_length_exceeded"
            }
        }
        """.data(using: .utf8)
        
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 400,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, errorJson)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        let stream = client.streamChatCompletions(
            messages: [ChatMessage(role: .user, content: "Diagnostic query")],
            systemPrompt: "",
            model: "qwen-2.5-7b"
        )
        
        do {
            for try await _ in stream {}
            XCTFail("Stream should have thrown on HTTP 400")
        } catch let error as HomeAIError {
            if case .serverError(let code, let msg) = error {
                XCTAssertEqual(code, 400)
                XCTAssertTrue(msg.contains("maximum context length is 8192 tokens"))
                XCTAssertTrue(error.localizedDescription.contains("Bad Request (400)"))
                XCTAssertTrue(error.localizedDescription.contains("maximum context length is 8192 tokens"))
            } else {
                XCTFail("Expected serverError(400, msg), got: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
    
    func testStreamChatCompletionsCompactsDiagnosticCSVAttachment() async throws {
        var capturedRequestBody: Data?
        MockURLProtocol.requestHandler = { request in
            if let body = request.httpBody {
                capturedRequestBody = body
            } else if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                var data = Data()
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count > 0 {
                        data.append(buffer, count: count)
                    } else {
                        break
                    }
                }
                capturedRequestBody = data
            }
            
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let sseData = "data: {\"choices\": [{\"delta\": {\"content\": \"Analysis complete.\"}}]}\n\ndata: [DONE]\n\n".data(using: .utf8)
            return (response, sseData)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        // Massive simulated CSV with 300 data rows + alternating empty rows
        var massiveCSV = "\"Device ID\",\"Sun City Center\",\"\",\"\"\n\"Time\",\"Temperature\",\"Relative Humidity\",\"VPD\""
        for i in 0..<300 {
            massiveCSV += "\n\"10/13/2026 12:\(String(format: "%02d", i % 60)) AM\",\"72.88\",\"64.78\",\"0.80\""
            massiveCSV += "\n\"\",\"\",\"\",\"\""
        }
        
        let docAttachment = MessageAttachment(
            fileName: "device_diagnostics.csv",
            attachmentType: .document,
            extractedText: massiveCSV
        )
        
        let message = ChatMessage(
            role: .user,
            content: "Please analyze this diagnostic CSV data.",
            attachments: [docAttachment]
        )
        
        let stream = client.streamChatCompletions(
            messages: [message],
            systemPrompt: "You are an expert analyst.",
            model: "qwen-2.5-7b"
        )
        
        var received = ""
        for try await token in stream {
            received += token
        }
        
        XCTAssertEqual(received, "Analysis complete.")
        XCTAssertNotNil(capturedRequestBody)
        if let bodyData = capturedRequestBody,
           let bodyJson = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
           let msgs = bodyJson["messages"] as? [[String: Any]],
           let userMsg = msgs.first(where: { ($0["role"] as? String) == "user" }),
           let content = userMsg["content"] as? String {
            // Empty rows must be stripped
            XCTAssertFalse(content.contains("\"\",\"\",\"\",\"\""))
            // Headers preserved
            XCTAssertTrue(content.contains("Sun City Center"))
            XCTAssertTrue(content.contains("Time"))
            XCTAssertTrue(content.contains("Temperature"))
        } else {
            XCTFail("Failed to parse captured request body")
        }
    }
    
    func testTokenEstimation() {
        XCTAssertEqual(HomeAIClient.estimateTokenCount(""), 0)
        XCTAssertGreaterThan(HomeAIClient.estimateTokenCount("Hello world, this is a test prompt."), 5)
        
        // Tabular data should have high token count estimate due to punctuation/numbers
        let csvLine = "\"10/13/2026 12:00 AM\",\"72.88\",\"64.78\",\"0.80\"\n"
        let estimated = HomeAIClient.estimateTokenCount(csvLine)
        XCTAssertGreaterThanOrEqual(estimated, 20)
    }
    
    func testStreamChatCompletionsEnforcesGlobalTokenBudgetWithLargeHistoryAndFailedMessages() async throws {
        var capturedRequestBody: Data?
        
        MockURLProtocol.requestHandler = { request in
            if let stream = request.httpBodyStream {
                var data = Data()
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count > 0 {
                        data.append(buffer, count: count)
                    } else {
                        break
                    }
                }
                capturedRequestBody = data
            }
            
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let sseData = "data: {\"choices\": [{\"delta\": {\"content\": \"Done.\"}}]}\n\ndata: [DONE]\n\n".data(using: .utf8)
            return (response, sseData)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        // Build 500 rows of CSV
        var largeCSV = "\"Device ID\",\"Sun City Center\",\"\",\"\"\n\"Time\",\"Temperature\",\"Relative Humidity\",\"VPD\""
        for i in 0..<500 {
            largeCSV += "\n\"10/13/2026 12:\(String(format: "%02d", i % 60)) AM\",\"72.88\",\"64.78\",\"0.80\""
        }
        
        let attachment1 = MessageAttachment(
            fileName: "prior_diagnostics.csv",
            attachmentType: .document,
            extractedText: largeCSV
        )
        let attachment2 = MessageAttachment(
            fileName: "current_diagnostics.csv",
            attachmentType: .document,
            extractedText: largeCSV
        )
        
        // Turn 1: User message with huge attachment
        let turn1User = ChatMessage(
            role: .user,
            content: "First turn with large CSV",
            attachments: [attachment1]
        )
        
        // Turn 1: Assistant message that failed
        let turn1FailedAssistant = ChatMessage(
            role: .assistant,
            content: "[Error generating response: Bad Request (400): Prompt too long]",
            status: "FAILED"
        )
        
        // Turn 2: Followup user message with another huge attachment
        let turn2User = ChatMessage(
            role: .user,
            content: "Here is the second dataset, please diagnose.",
            attachments: [attachment2]
        )
        
        let allMessages = [turn1User, turn1FailedAssistant, turn2User]
        
        let stream = client.streamChatCompletions(
            messages: allMessages,
            systemPrompt: "You are a private AI assistant.",
            model: "qwen-2.5-7b"
        )
        
        var output = ""
        for try await token in stream {
            output += token
        }
        
        XCTAssertEqual(output, "Done.")
        XCTAssertNotNil(capturedRequestBody)
        
        guard let bodyData = capturedRequestBody,
              let bodyJson = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
              let msgs = bodyJson["messages"] as? [[String: Any]] else {
            XCTFail("Failed to parse request JSON")
            return
        }
        
        // Failed assistant message must NOT be in the sent messages payload
        let hasFailedAssistant = msgs.contains { msg in
            let content = (msg["content"] as? String) ?? ""
            return content.contains("Error generating response")
        }
        XCTAssertFalse(hasFailedAssistant, "Failed assistant messages must be omitted from prompt payload")
        
        // Historical attachment must be omitted/compacted rather than repeating all 500 rows
        if let priorMsg = msgs.first(where: { ($0["role"] as? String) == "user" && (($0["content"] as? String)?.contains("First turn") == true) }),
           let priorContent = priorMsg["content"] as? String {
            XCTAssertTrue(priorContent.contains("omitted from prior turn to conserve context window"),
                          "Historical attachment should have summarized placeholder")
        }
        
        // Total request prompt tokens must be well within model context limits (< 8192 tokens for qwen-2.5-7b default)
        var totalTokens = 0
        for msg in msgs {
            totalTokens += HomeAIClient.estimateMessageTokens(msg)
        }
        XCTAssertLessThanOrEqual(totalTokens, 6144, "Total prompt must be under 75% of model max context")
    }
    
    func testEvaluatePromptWithConfiguredContextWindow() {
        let largeCSV = "\"Time\",\"Temperature\",\"Relative Humidity\",\"VPD\"\n\"10/13/2026 12:00 AM\",\"72.88\",\"64.78\",\"0.80\"\n"
        let attachment = MessageAttachment(fileName: "data.csv", attachmentType: .document, extractedText: largeCSV)
        let message = ChatMessage(role: .user, content: "Analyze this", attachments: [attachment])
        
        let settings = HomeAIModelSettings(maxContextWindow: 8192)
        let eval = HomeAIClient.evaluatePrompt(
            messages: [message],
            systemPrompt: "You are an assistant.",
            model: "test-model",
            modelSettings: settings
        )
        
        XCTAssertEqual(eval.maxContext, 8192)
        XCTAssertFalse(eval.willExceed)
        XCTAssertGreaterThan(eval.totalTokens, 0)
    }
    
    func testSessionTimeoutConfigurations() {
        let defaultSession = HomeAIClient.defaultSession
        XCTAssertGreaterThanOrEqual(defaultSession.configuration.timeoutIntervalForRequest, 60.0)
        XCTAssertGreaterThanOrEqual(defaultSession.configuration.timeoutIntervalForResource, 600.0)
        
        let streamingSession = HomeAIClient.streamingSession
        XCTAssertGreaterThanOrEqual(streamingSession.configuration.timeoutIntervalForRequest, 120.0)
        XCTAssertGreaterThanOrEqual(streamingSession.configuration.timeoutIntervalForResource, 1800.0)
    }
    
    func testStreamChatCompletionsCompletesOnDone() async throws {
        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            )!
            let sseStreamData = """
            data: {"choices":[{"delta":{"content":"Analysis complete."}}]}
            
            data: [DONE]
            
            """.data(using: .utf8)
            return (response, sseStreamData)
        }
        
        let client = HomeAIClient(
            baseURL: URL(string: "http://127.0.0.1:1234/v1")!,
            session: mockSession
        )
        
        let stream = client.streamChatCompletions(
            messages: [ChatMessage(role: .user, content: "Diagnostic check")],
            systemPrompt: "You are a plant scientist.",
            model: "qwen-2.5-7b"
        )
        
        var tokens: [String] = []
        for try await token in stream {
            tokens.append(token)
        }
        
        XCTAssertEqual(tokens, ["Analysis complete."])
    }
}

