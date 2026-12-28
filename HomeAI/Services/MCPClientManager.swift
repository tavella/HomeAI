import Foundation
import Observation
import MCP

public struct MCPDiscoveredTool: Identifiable, Hashable, Codable, Sendable {
    public let serverID: UUID
    public let serverName: String
    public let name: String
    public let title: String?
    public let description: String?
    public let inputSchemaJSON: Data
    
    public var id: String { "\(serverID.uuidString)::\(name)" }
    
    public init(
        serverID: UUID,
        serverName: String,
        name: String,
        title: String? = nil,
        description: String? = nil,
        inputSchemaJSON: Data
    ) {
        self.serverID = serverID
        self.serverName = serverName
        self.name = name
        self.title = title
        self.description = description
        self.inputSchemaJSON = inputSchemaJSON
    }
    
    public func parametersDictionary() -> [String: Any] {
        var schema: [String: Any] = [:]
        if let decoded = try? JSONSerialization.jsonObject(with: inputSchemaJSON) as? [String: Any] {
            schema = decoded
        }
        if schema["type"] == nil {
            schema["type"] = "object"
        }
        if schema["properties"] == nil {
            schema["properties"] = [String: Any]()
        }
        return schema
    }
}

public enum MCPConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected(toolCount: Int)
    case error(String)
    
    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

public struct MCPToolRoute: Sendable, Equatable {
    public let serverID: UUID
    public let serverName: String
    public let rawToolName: String
    public let exposedToolName: String
    
    public init(serverID: UUID, serverName: String, rawToolName: String, exposedToolName: String) {
        self.serverID = serverID
        self.serverName = serverName
        self.rawToolName = rawToolName
        self.exposedToolName = exposedToolName
    }
}

public struct MCPToolExecutionResult: Sendable, Equatable {
    public let output: String
    public let isError: Bool
    public let serverName: String
    public let rawToolName: String
    public let exposedToolName: String
    public let durationMs: Int
    
    public init(
        output: String,
        isError: Bool,
        serverName: String,
        rawToolName: String,
        exposedToolName: String,
        durationMs: Int
    ) {
        self.output = output
        self.isError = isError
        self.serverName = serverName
        self.rawToolName = rawToolName
        self.exposedToolName = exposedToolName
        self.durationMs = durationMs
    }
}

public enum MCPClientError: LocalizedError, Equatable {
    case invalidEndpointURL
    case serverDisabled
    case toolNotFound(String)
    case invalidToolArguments(String)
    
    public var errorDescription: String? {
        switch self {
        case .invalidEndpointURL:
            return "Invalid MCP server URL. Use http:// or https:// with a valid host."
        case .serverDisabled:
            return "This MCP server is currently disabled."
        case .toolNotFound(let name):
            return "MCP tool '\(name)' is not available on any enabled server."
        case .invalidToolArguments(let detail):
            return "Invalid JSON arguments for tool call: \(detail)"
        }
    }
}

@MainActor
@Observable
public final class MCPClientManager {
    public static let shared = MCPClientManager()
    
    public var connectionStates: [UUID: MCPConnectionState] = [:]
    public var discoveredToolsByServer: [UUID: [MCPDiscoveredTool]] = [:]
    
    /// Optional hook used by unit tests to inject a `MockURLProtocol`-backed `URLSessionConfiguration`.
    public var sessionConfigurationProvider: (@Sendable (URL, String?, Bool) -> URLSessionConfiguration)?
    
    private struct ActiveSession {
        let client: Client
        let transport: HTTPClientTransport
        let endpointURLString: String
        let allowSelfSignedTLS: Bool
        let tokenFingerprint: String
    }
    
    private var activeSessions: [UUID: ActiveSession] = [:]
    private var toolRoutes: [String: MCPToolRoute] = [:]
    
    private init() {}
    
    // MARK: - URLSessionConfiguration Builder
    
    public nonisolated static func makeSessionConfiguration(
        endpointURL: URL,
        bearerToken: String?,
        allowSelfSignedTLS: Bool
    ) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 600
        
        if let token = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            configuration.httpAdditionalHeaders = [
                "Authorization": "Bearer \(token)"
            ]
        }
        
        if allowSelfSignedTLS && endpointURL.scheme?.lowercased() == "https" {
            MCPSelfSignedTLSURLProtocol.registerTrustedEndpoint(endpointURL)
            configuration.protocolClasses = [MCPSelfSignedTLSURLProtocol.self] + (configuration.protocolClasses ?? [])
        }
        
        return configuration
    }
    
    // MARK: - Tool Namespacing
    
    public nonisolated static func exposedToolName(serverID: UUID, rawToolName: String) -> String {
        let hex = serverID.uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let prefix = "mcp_\(hex.prefix(8))__"
        let sanitized = String(rawToolName.map { char in
            (char.isASCII && (char.isLetter || char.isNumber || char == "_" || char == "-")) ? char : "_"
        })
        let maxSuffixLen = max(1, 64 - prefix.count)
        let truncated = String(sanitized.prefix(maxSuffixLen))
        return prefix + truncated
    }
    
    public func displayInfo(forExposedToolName name: String) -> (serverName: String?, toolName: String) {
        if let route = toolRoutes[name] {
            return (route.serverName, route.rawToolName)
        }
        if name.hasPrefix("mcp_"), let range = name.range(of: "__") {
            let prefixPart = name[..<range.lowerBound]
            if prefixPart.count == 12 { // "mcp_" (4) + 8 hex chars
                let raw = String(name[range.upperBound...])
                return (nil, raw.isEmpty ? name : raw)
            }
        }
        return (nil, name)
    }
    
    // MARK: - Connection & Discovery
    
    @discardableResult
    public func testConnection(
        for snapshot: MCPServerSnapshot,
        bearerTokenOverride: String? = nil
    ) async throws -> [MCPDiscoveredTool] {
        guard let endpointURL = snapshot.endpointURL else {
            let err = MCPClientError.invalidEndpointURL
            connectionStates[snapshot.id] = .error(err.localizedDescription)
            throw err
        }
        
        connectionStates[snapshot.id] = .connecting
        await disconnect(serverID: snapshot.id, preserveState: true)
        
        let resolvedToken: String?
        if let override = bearerTokenOverride {
            resolvedToken = override.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            resolvedToken = await KeychainManager.shared.getMCPBearerToken(for: snapshot.id)
        }
        
        do {
            let (client, transport) = try await connectClient(
                endpointURL: endpointURL,
                bearerToken: resolvedToken,
                allowSelfSignedTLS: snapshot.allowSelfSignedTLS
            )
            let tools = try await fetchAllTools(from: client, serverID: snapshot.id, serverName: snapshot.name)
            
            activeSessions[snapshot.id] = ActiveSession(
                client: client,
                transport: transport,
                endpointURLString: endpointURL.absoluteString,
                allowSelfSignedTLS: snapshot.allowSelfSignedTLS,
                tokenFingerprint: Self.tokenFingerprint(resolvedToken)
            )
            discoveredToolsByServer[snapshot.id] = tools
            connectionStates[snapshot.id] = .connected(toolCount: tools.count)
            AppLogger.network.info("Connected to MCP server '\(snapshot.name, privacy: .private)' with \(tools.count) tool(s).")
            return tools
        } catch {
            let message = error.localizedDescription
            connectionStates[snapshot.id] = .error(message)
            AppLogger.network.error("MCP connection test failed for '\(snapshot.name, privacy: .private)': \(message, privacy: .private)")
            throw error
        }
    }
    
    public func disconnect(serverID: UUID) async {
        await disconnect(serverID: serverID, preserveState: false)
    }
    
    private func disconnect(serverID: UUID, preserveState: Bool) async {
        if let session = activeSessions.removeValue(forKey: serverID) {
            await session.client.disconnect()
        }
        if !preserveState {
            connectionStates[serverID] = .disconnected
            toolRoutes = toolRoutes.filter { $0.value.serverID != serverID }
        }
    }
    
    public func disconnectAll() async {
        let ids = Array(activeSessions.keys)
        for id in ids {
            await disconnect(serverID: id)
        }
    }
    
    // MARK: - OpenAI Tool Definitions
    
    public func prepareOpenAITools(for servers: [MCPServerSnapshot]) async -> [[String: Any]] {
        let enabledServers = servers.filter { $0.isEnabled }
        let enabledIDs = Set(enabledServers.map(\.id))
        
        // Disconnect any sessions that are no longer enabled/present
        for activeID in Array(activeSessions.keys) where !enabledIDs.contains(activeID) {
            await disconnect(serverID: activeID)
        }
        
        var openAITools: [[String: Any]] = []
        var updatedRoutes: [String: MCPToolRoute] = [:]
        
        for server in enabledServers {
            guard server.endpointURL != nil else { continue }
            
            let tools: [MCPDiscoveredTool]
            do {
                tools = try await ensureConnectedAndListTools(for: server)
            } catch {
                AppLogger.network.warning("Skipping MCP server '\(server.name, privacy: .private)' during tool preparation: \(error.localizedDescription, privacy: .private)")
                continue
            }
            
            for tool in tools where !server.disabledToolNames.contains(tool.name) {
                var exposed = Self.exposedToolName(serverID: server.id, rawToolName: tool.name)
                if updatedRoutes[exposed] != nil {
                    var suffix = 2
                    while updatedRoutes["\(exposed.prefix(60))_\(suffix)"] != nil {
                        suffix += 1
                    }
                    exposed = "\(exposed.prefix(60))_\(suffix)"
                }
                
                updatedRoutes[exposed] = MCPToolRoute(
                    serverID: server.id,
                    serverName: server.name.isEmpty ? "MCP Server" : server.name,
                    rawToolName: tool.name,
                    exposedToolName: exposed
                )
                
                var functionDef: [String: Any] = [
                    "name": exposed,
                    "parameters": tool.parametersDictionary()
                ]
                if let desc = tool.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                    functionDef["description"] = desc
                } else if let title = tool.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                    functionDef["description"] = title
                }
                
                openAITools.append([
                    "type": "function",
                    "function": functionDef
                ])
            }
        }
        
        self.toolRoutes = updatedRoutes
        return openAITools
    }
    
    // MARK: - Tool Execution
    
    public func executeToolCall(
        exposedName: String,
        argumentsJSON: String,
        enabledServers: [MCPServerSnapshot]
    ) async -> MCPToolExecutionResult {
        let startedAt = Date()
        
        guard let route = resolveRoute(for: exposedName, enabledServers: enabledServers),
              let server = enabledServers.first(where: { $0.id == route.serverID && $0.isEnabled }) else {
            let info = displayInfo(forExposedToolName: exposedName)
            let duration = Int(Date().timeIntervalSince(startedAt) * 1000)
            return MCPToolExecutionResult(
                output: "Error: MCP tool '\(info.toolName)' is unavailable or its server is disabled.",
                isError: true,
                serverName: info.serverName ?? "MCP",
                rawToolName: info.toolName,
                exposedToolName: exposedName,
                durationMs: duration
            )
        }
        
        let decodedArgs: [String: Value]?
        do {
            decodedArgs = try Self.decodeArguments(from: argumentsJSON)
        } catch {
            let duration = Int(Date().timeIntervalSince(startedAt) * 1000)
            return MCPToolExecutionResult(
                output: "Error: Invalid JSON arguments for '\(route.rawToolName)': \(error.localizedDescription)",
                isError: true,
                serverName: route.serverName,
                rawToolName: route.rawToolName,
                exposedToolName: exposedName,
                durationMs: duration
            )
        }
        
        // Execute with one automatic reconnect attempt if the HTTP/SSE session expired
        for attempt in 0..<2 {
            do {
                let client = try await ensureActiveClient(for: server, forceReconnect: attempt > 0)
                let result: (content: [Tool.Content], isError: Bool?) = try await client.callTool(
                    name: route.rawToolName,
                    arguments: decodedArgs
                )
                let output = Self.serializeToolContent(result.content)
                let duration = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
                return MCPToolExecutionResult(
                    output: output,
                    isError: result.isError ?? false,
                    serverName: route.serverName,
                    rawToolName: route.rawToolName,
                    exposedToolName: exposedName,
                    durationMs: duration
                )
            } catch is CancellationError {
                let duration = Int(Date().timeIntervalSince(startedAt) * 1000)
                return MCPToolExecutionResult(
                    output: "Tool call cancelled.",
                    isError: true,
                    serverName: route.serverName,
                    rawToolName: route.rawToolName,
                    exposedToolName: exposedName,
                    durationMs: duration
                )
            } catch {
                if attempt == 0 {
                    AppLogger.network.warning("MCP callTool failed for '\(route.rawToolName, privacy: .private)', retrying with fresh session: \(error.localizedDescription, privacy: .private)")
                    await disconnect(serverID: server.id, preserveState: true)
                    continue
                }
                let duration = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
                connectionStates[server.id] = .error(error.localizedDescription)
                return MCPToolExecutionResult(
                    output: "Error calling MCP tool '\(route.rawToolName)': \(error.localizedDescription)",
                    isError: true,
                    serverName: route.serverName,
                    rawToolName: route.rawToolName,
                    exposedToolName: exposedName,
                    durationMs: duration
                )
            }
        }
        
        let duration = Int(Date().timeIntervalSince(startedAt) * 1000)
        return MCPToolExecutionResult(
            output: "Error calling MCP tool '\(route.rawToolName)'.",
            isError: true,
            serverName: route.serverName,
            rawToolName: route.rawToolName,
            exposedToolName: exposedName,
            durationMs: duration
        )
    }
    
    // MARK: - Internal Helpers
    
    private func connectClient(
        endpointURL: URL,
        bearerToken: String?,
        allowSelfSignedTLS: Bool
    ) async throws -> (Client, HTTPClientTransport) {
        let config = sessionConfigurationProvider?(endpointURL, bearerToken, allowSelfSignedTLS)
            ?? Self.makeSessionConfiguration(
                endpointURL: endpointURL,
                bearerToken: bearerToken,
                allowSelfSignedTLS: allowSelfSignedTLS
            )
        
        let transport = HTTPClientTransport(
            endpoint: endpointURL,
            configuration: config,
            streaming: true
        )
        let client = Client(name: "HomeAI", version: "1.0.0")
        _ = try await client.connect(transport: transport)
        return (client, transport)
    }
    
    private func fetchAllTools(
        from client: Client,
        serverID: UUID,
        serverName: String
    ) async throws -> [MCPDiscoveredTool] {
        var collected: [Tool] = []
        var cursor: String? = nil
        var pageCount = 0
        let maxPages = 20
        
        repeat {
            try Task.checkCancellation()
            let response = try await client.listTools(cursor: cursor)
            collected.append(contentsOf: response.tools)
            if let next = response.nextCursor, !next.isEmpty {
                cursor = next
            } else {
                cursor = nil
            }
            pageCount += 1
        } while cursor != nil && pageCount < maxPages
        
        let encoder = JSONEncoder()
        let displayServerName = serverName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "MCP Server" : serverName
        
        return collected.map { tool in
            let schemaData = (try? encoder.encode(tool.inputSchema)) ?? Data("{\"type\":\"object\",\"properties\":{}}".utf8)
            return MCPDiscoveredTool(
                serverID: serverID,
                serverName: displayServerName,
                name: tool.name,
                title: tool.title,
                description: tool.description,
                inputSchemaJSON: schemaData
            )
        }
    }
    
    private func ensureConnectedAndListTools(for server: MCPServerSnapshot) async throws -> [MCPDiscoveredTool] {
        guard let endpointURL = server.endpointURL else {
            throw MCPClientError.invalidEndpointURL
        }
        
        let token = await KeychainManager.shared.getMCPBearerToken(for: server.id)
        let fingerprint = Self.tokenFingerprint(token)
        
        if let existing = activeSessions[server.id],
           existing.endpointURLString == endpointURL.absoluteString,
           existing.allowSelfSignedTLS == server.allowSelfSignedTLS,
           existing.tokenFingerprint == fingerprint,
           let cachedTools = discoveredToolsByServer[server.id] {
            return cachedTools
        }
        
        return try await testConnection(for: server, bearerTokenOverride: token)
    }
    
    private func ensureActiveClient(for server: MCPServerSnapshot, forceReconnect: Bool) async throws -> Client {
        guard let endpointURL = server.endpointURL else {
            throw MCPClientError.invalidEndpointURL
        }
        
        let token = await KeychainManager.shared.getMCPBearerToken(for: server.id)
        let fingerprint = Self.tokenFingerprint(token)
        
        if !forceReconnect,
           let existing = activeSessions[server.id],
           existing.endpointURLString == endpointURL.absoluteString,
           existing.allowSelfSignedTLS == server.allowSelfSignedTLS,
           existing.tokenFingerprint == fingerprint {
            return existing.client
        }
        
        await disconnect(serverID: server.id, preserveState: true)
        connectionStates[server.id] = .connecting
        let (client, transport) = try await connectClient(
            endpointURL: endpointURL,
            bearerToken: token,
            allowSelfSignedTLS: server.allowSelfSignedTLS
        )
        activeSessions[server.id] = ActiveSession(
            client: client,
            transport: transport,
            endpointURLString: endpointURL.absoluteString,
            allowSelfSignedTLS: server.allowSelfSignedTLS,
            tokenFingerprint: fingerprint
        )
        let cachedCount = discoveredToolsByServer[server.id]?.count ?? 0
        connectionStates[server.id] = .connected(toolCount: cachedCount)
        return client
    }
    
    private func resolveRoute(for name: String, enabledServers: [MCPServerSnapshot]) -> MCPToolRoute? {
        if let direct = toolRoutes[name] {
            return direct
        }
        // Fallback: if a local model omits the namespace prefix and calls the raw tool name unambiguously
        let matchingRoutes = toolRoutes.values.filter { $0.rawToolName == name }
        if matchingRoutes.count == 1, let onlyMatch = matchingRoutes.first {
            return onlyMatch
        }
        // Fallback: construct route from discoveredToolsByServer if toolRoutes hasn't been populated yet
        for server in enabledServers where server.isEnabled {
            if let tools = discoveredToolsByServer[server.id],
               let match = tools.first(where: {
                   !server.disabledToolNames.contains($0.name) &&
                   (Self.exposedToolName(serverID: server.id, rawToolName: $0.name) == name || $0.name == name)
               }) {
                let exposed = Self.exposedToolName(serverID: server.id, rawToolName: match.name)
                return MCPToolRoute(
                    serverID: server.id,
                    serverName: server.name.isEmpty ? "MCP Server" : server.name,
                    rawToolName: match.name,
                    exposedToolName: exposed
                )
            }
        }
        return nil
    }
    
    public nonisolated static func decodeArguments(from argumentsJSON: String) throws -> [String: Value]? {
        let trimmed = argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "{}" {
            return nil
        }
        guard let data = trimmed.data(using: .utf8) else {
            throw MCPClientError.invalidToolArguments("Non-UTF8 arguments payload")
        }
        let decoded = try JSONDecoder().decode([String: Value].self, from: data)
        return decoded.isEmpty ? nil : decoded
    }
    
    public nonisolated static func serializeToolContent(_ content: [Tool.Content]) -> String {
        guard !content.isEmpty else {
            return "(Tool completed with no output)"
        }
        
        guard let encoded = try? JSONEncoder().encode(content),
              let items = try? JSONSerialization.jsonObject(with: encoded) as? [[String: Any]] else {
            return String(describing: content)
        }
        
        var parts: [String] = []
        for item in items {
            let type = (item["type"] as? String) ?? ""
            switch type {
            case "text":
                if let text = item["text"] as? String, !text.isEmpty {
                    parts.append(text)
                }
            case "image":
                let mime = (item["mimeType"] as? String) ?? "image/*"
                let len = (item["data"] as? String)?.count ?? 0
                parts.append("[Image result: \(mime), \(len) base64 chars]")
            case "audio":
                let mime = (item["mimeType"] as? String) ?? "audio/*"
                let len = (item["data"] as? String)?.count ?? 0
                parts.append("[Audio result: \(mime), \(len) base64 chars]")
            case "resource":
                if let resource = item["resource"] as? [String: Any] {
                    let uri = resource["uri"] as? String
                    if let text = resource["text"] as? String {
                        if let uri = uri, !uri.isEmpty {
                            parts.append("[Resource: \(uri)]\n\(text)")
                        } else {
                            parts.append(text)
                        }
                    } else if let resData = try? JSONSerialization.data(withJSONObject: resource, options: [.sortedKeys]),
                              let jsonStr = String(data: resData, encoding: .utf8) {
                        parts.append(jsonStr)
                    }
                }
            case "resource_link":
                let uri = (item["uri"] as? String) ?? ""
                let name = (item["name"] as? String) ?? uri
                parts.append("[\(name)](\(uri))")
            default:
                if let fallbackData = try? JSONSerialization.data(withJSONObject: item, options: [.sortedKeys]),
                   let jsonStr = String(data: fallbackData, encoding: .utf8) {
                    parts.append(jsonStr)
                }
            }
        }
        
        let joined = parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? "(Tool completed with no output)" : joined
    }
    
    private nonisolated static func tokenFingerprint(_ token: String?) -> String {
        guard let token = token, !token.isEmpty else { return "" }
        return "\(token.count):\(token.hashValue)"
    }
}
