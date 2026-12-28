import Foundation
import SwiftData

@Model
public final class MCPServerConfig: Identifiable {
    public var id: UUID = UUID()
    public var name: String = ""
    public var endpointURLString: String = ""
    public var isEnabled: Bool = true
    public var allowSelfSignedTLS: Bool = false
    public var disabledToolNames: [String] = []
    
    public init(
        id: UUID = UUID(),
        name: String = "",
        endpointURLString: String = "",
        isEnabled: Bool = true,
        allowSelfSignedTLS: Bool = false,
        disabledToolNames: [String] = []
    ) {
        self.id = id
        self.name = name
        self.endpointURLString = endpointURLString
        self.isEnabled = isEnabled
        self.allowSelfSignedTLS = allowSelfSignedTLS
        self.disabledToolNames = disabledToolNames
    }
    
    public var endpointURL: URL? {
        let trimmed = endpointURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }
    
    public func isToolEnabled(_ toolName: String) -> Bool {
        !disabledToolNames.contains(toolName)
    }
    
    public func setToolEnabled(_ enabled: Bool, toolName: String) {
        if enabled {
            disabledToolNames.removeAll { $0 == toolName }
        } else if !disabledToolNames.contains(toolName) {
            disabledToolNames.append(toolName)
        }
    }
    
    // MARK: - Keychain Bearer Token Storage
    
    public func fetchBearerToken() async -> String {
        await KeychainManager.shared.getMCPBearerToken(for: id) ?? ""
    }
    
    public func saveBearerToken(_ token: String) async throws {
        try await KeychainManager.shared.saveMCPBearerToken(token, for: id)
    }
    
    public func deleteBearerToken() async {
        try? await KeychainManager.shared.deleteMCPBearerToken(for: id)
    }
}

/// Sendable value snapshot of `MCPServerConfig` for safe actor/async boundary crossing.
public struct MCPServerSnapshot: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let name: String
    public let endpointURLString: String
    public let isEnabled: Bool
    public let allowSelfSignedTLS: Bool
    public let disabledToolNames: Set<String>
    
    public init(
        id: UUID,
        name: String,
        endpointURLString: String,
        isEnabled: Bool,
        allowSelfSignedTLS: Bool,
        disabledToolNames: Set<String> = []
    ) {
        self.id = id
        self.name = name
        self.endpointURLString = endpointURLString
        self.isEnabled = isEnabled
        self.allowSelfSignedTLS = allowSelfSignedTLS
        self.disabledToolNames = disabledToolNames
    }
    
    @MainActor
    public init(from config: MCPServerConfig) {
        self.id = config.id
        self.name = config.name
        self.endpointURLString = config.endpointURLString
        self.isEnabled = config.isEnabled
        self.allowSelfSignedTLS = config.allowSelfSignedTLS
        self.disabledToolNames = Set(config.disabledToolNames)
    }
    
    public var endpointURL: URL? {
        let trimmed = endpointURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }
}
