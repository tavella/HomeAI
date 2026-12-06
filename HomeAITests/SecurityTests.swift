import XCTest
import UIKit
@testable import HomeAI

@MainActor
final class SecurityTests: XCTestCase {
    
    func testSSEParserMaxLineLengthExceeded() {
        // Create an oversized line (> 1MB)
        let oversizedPayload = String(repeating: "A", count: SSEParser.maxLineLength + 10)
        let line = "data: {\"choices\":[{\"delta\":{\"content\":\"\(oversizedPayload)\"}}]}"
        
        let result = SSEParser.parseChunk(from: line)
        XCTAssertNil(result, "SSEParser must reject payloads exceeding the maxLineLength boundary check")
    }
    
    func testSSEParserValidChunk() {
        let line = "data: {\"choices\":[{\"delta\":{\"content\":\"Hello World\"}}]}"
        let result = SSEParser.parseChunk(from: line)
        XCTAssertEqual(result, "Hello World")
    }
    
    func testSSEParserDonePayload() {
        let line = "data: [DONE]"
        let result = SSEParser.parseChunk(from: line)
        XCTAssertNil(result)
    }
    
    @MainActor
    func testHomeAIClientInvalidURLScheme() async {
        let originalHost = ConnectionManager.shared.hostName
        ConnectionManager.shared.hostName = "ftp://100.64.0.1"
        let client = HomeAIClient()
        
        do {
            _ = try await client.fetchModels()
            XCTFail("HomeAIClient should throw error on invalid scheme")
        } catch HomeAIError.invalidURL {
            // Success: expected error
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
        ConnectionManager.shared.hostName = originalHost
    }
    
    func testDocumentExporterFileProtectionAndCleanup() throws {
        let exporter = DocumentExporter.shared
        let fileName = "test_export.txt"
        
        guard let fileURL = exporter.createTemporaryFile(content: "Sensitive export text", fileName: fileName) else {
            XCTFail("Failed to create temporary file")
            return
        }
        
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertTrue(fileURL.path.contains("SecureExports"), "Temporary export files must be created within dedicated SecureExports directory")
        
        // Verify File Protection Attribute (if present on environment)
        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        if let protection = attributes[.protectionKey] as? FileProtectionType {
            XCTAssertEqual(protection, .complete, "Temporary files must use .complete FileProtectionType")
        }
        
        // Test Cleanup
        exporter.cleanupTemporaryFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path), "cleanupTemporaryFiles must remove temporary export files")
    }
    
    func testConnectionManagerBaseURLSanitization() {
        let connection = ConnectionManager.shared
        let originalHost = connection.hostName
        let originalPort = connection.port
        defer {
            connection.hostName = originalHost
            connection.port = originalPort
        }
        connection.hostName = " http://100.64.0.1 "
        connection.port = 1234
        
        XCTAssertEqual(connection.baseURL.absoluteString, "http://100.64.0.1:1234/v1")
    }
    
    func testConnectionManagerBaseURLWithEmbeddedPortRespectsExplicitPort() {
        let connection = ConnectionManager.shared
        let originalHost = connection.hostName
        let originalPort = connection.port
        defer {
            connection.hostName = originalHost
            connection.port = originalPort
        }
        // Even if hostName has an embedded legacy port like 1234, baseURL must honor connection.port
        connection.hostName = "100.64.0.1:1234"
        connection.port = 8000
        XCTAssertEqual(connection.baseURL.absoluteString, "http://100.64.0.1:8000/v1")
        
        // With http scheme prefix and legacy port in host string
        connection.hostName = "http://100.64.0.1:1234"
        connection.port = 8000
        XCTAssertEqual(connection.baseURL.absoluteString, "http://100.64.0.1:8000/v1")
    }
    
    func testHostSanitization() {
        XCTAssertEqual(ConnectionManager.sanitizeHost("http://100.64.0.1:1234"), "100.64.0.1")
        XCTAssertEqual(ConnectionManager.sanitizeHost("100.64.0.1:8000"), "100.64.0.1")
        XCTAssertEqual(ConnectionManager.sanitizeHost("https://omlx.local:1234/v1"), "omlx.local")
        XCTAssertEqual(ConnectionManager.sanitizeHost("  omlx.local  "), "omlx.local")
    }
    
    func testHostPresetDefaultsToPort8000() {
        let preset = HostPreset(name: "Local Server", hostname: "100.64.0.1")
        XCTAssertEqual(preset.port, 8000, "Default port for presets must be 8000 (oMLX standard)")
    }
    
    func testHomeAIClientSuppressesApiKeyOverCleartextPublicHTTP() async throws {
        var capturedAuthHeader: String?
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        defer { MockURLProtocol.requestHandler = nil }
        
        MockURLProtocol.requestHandler = { request in
            capturedAuthHeader = request.value(forHTTPHeaderField: "Authorization")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, "{\"data\": []}".data(using: .utf8))
        }
        
        // 1. Cleartext HTTP to public internet domain MUST suppress Authorization header
        let publicHttpClient = HomeAIClient(
            baseURL: URL(string: "http://api.example.com:8000/v1")!,
            apiKey: "sensitive-token",
            session: mockSession
        )
        _ = try await publicHttpClient.fetchModels()
        XCTAssertNil(capturedAuthHeader, "API key must never be sent over cleartext HTTP to a public domain")
        
        // 2. HTTPS to public internet domain MUST include Authorization header
        let publicHttpsClient = HomeAIClient(
            baseURL: URL(string: "https://api.example.com/v1")!,
            apiKey: "sensitive-token",
            session: mockSession
        )
        _ = try await publicHttpsClient.fetchModels()
        XCTAssertEqual(capturedAuthHeader, "Bearer sensitive-token")
        
        // 3. HTTP to Tailscale / private LAN address MUST include Authorization header
        capturedAuthHeader = nil
        let tailscaleClient = HomeAIClient(
            baseURL: URL(string: "http://100.64.0.1:8000/v1")!,
            apiKey: "sensitive-token",
            session: mockSession
        )
        _ = try await tailscaleClient.fetchModels()
        XCTAssertEqual(capturedAuthHeader, "Bearer sensitive-token")
    }
    
    func testDeleteCachedPreviewRemovesPreviewFile() throws {
        let session = Conversation(title: "Preview Security Test")
        let msg = ChatMessage(role: .user, content: "Confidential note")
        session.addMessage(msg)
        
        let viewModel = ChatViewModel()
        viewModel.saveSessionScreenshot(session: session, messages: [msg])
        
        let previewURL = FileManager.default.temporaryDirectory.appendingPathComponent("session_preview_\(session.id.uuidString).jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: previewURL.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: previewURL.path)
        if let protection = attributes[.protectionKey] as? FileProtectionType {
            XCTAssertEqual(protection, .complete)
        }
        ConnectionManager.shared.deleteCachedPreview(for: session.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: previewURL.path))
    }
    
    func testPolicyUsesHardcodedDefaultWhenNoPreviousConnectionMade() {
        let connection = ConnectionManager.shared
        let originalHost = connection.hostName
        let originalPort = connection.port
        let originalWasSuccessful = connection.wasLastConnectionSuccessful
        let originalLastHost = connection.lastSuccessfulHost
        let originalLastPort = connection.lastSuccessfulPort
        defer {
            connection.hostName = originalHost
            connection.port = originalPort
            connection.wasLastConnectionSuccessful = originalWasSuccessful
            connection.lastSuccessfulHost = originalLastHost
            connection.lastSuccessfulPort = originalLastPort
        }
        
        // Rule 1: If a connection was not made beforehand, use the default settings you've hardcoded.
        connection.wasLastConnectionSuccessful = false
        connection.lastSuccessfulHost = ""
        connection.applyConnectionSettingsPolicy()
        
        XCTAssertEqual(connection.hostName, ConnectionManager.defaultHost)
        XCTAssertEqual(connection.port, ConnectionManager.defaultPort)
    }
    
    func testPolicyUsesPriorSessionSettingsByDefaultWhenPreviousConnectionSuccessful() {
        let connection = ConnectionManager.shared
        let originalHost = connection.hostName
        let originalPort = connection.port
        let originalWasSuccessful = connection.wasLastConnectionSuccessful
        let originalLastHost = connection.lastSuccessfulHost
        let originalLastPort = connection.lastSuccessfulPort
        defer {
            connection.hostName = originalHost
            connection.port = originalPort
            connection.wasLastConnectionSuccessful = originalWasSuccessful
            connection.lastSuccessfulHost = originalLastHost
            connection.lastSuccessfulPort = originalLastPort
        }
        
        // Rule 2: IF a previous connection was made during prior session, use those connection settings by default
        connection.lastSuccessfulHost = "192.168.1.99"
        connection.lastSuccessfulPort = 8888
        connection.wasLastConnectionSuccessful = true
        connection.hostName = "different-host"
        connection.applyConnectionSettingsPolicy()
        
        XCTAssertEqual(connection.hostName, "192.168.1.99")
        XCTAssertEqual(connection.port, 8888)
        XCTAssertTrue(connection.isConnected)
    }
    
    func testPolicyOnlyUsesDefaultSettingsIfPreviousConnectionNotSuccessful() {
        let connection = ConnectionManager.shared
        let originalHost = connection.hostName
        let originalPort = connection.port
        let originalWasSuccessful = connection.wasLastConnectionSuccessful
        let originalLastHost = connection.lastSuccessfulHost
        let originalLastPort = connection.lastSuccessfulPort
        defer {
            connection.hostName = originalHost
            connection.port = originalPort
            connection.wasLastConnectionSuccessful = originalWasSuccessful
            connection.lastSuccessfulHost = originalLastHost
            connection.lastSuccessfulPort = originalLastPort
        }
        
        // Rule 3: Only use the default settings if a previous server connection was not made successfully
        connection.lastSuccessfulHost = "192.168.1.99"
        connection.lastSuccessfulPort = 8888
        connection.wasLastConnectionSuccessful = false // failed
        connection.applyConnectionSettingsPolicy()
        
        XCTAssertEqual(connection.hostName, ConnectionManager.defaultHost)
        XCTAssertEqual(connection.port, ConnectionManager.defaultPort)
        XCTAssertFalse(connection.isConnected)
    }
}
