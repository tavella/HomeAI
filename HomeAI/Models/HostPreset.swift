import Foundation
import SwiftData

@Model
public final class HostPreset: Identifiable {
    public var id: UUID = UUID()
    public var name: String = ""
    public var hostname: String = ""
    public var port: Int = 8000
    public var isDefault: Bool = false
    public var createdAt: Date = Date()
    
    public init(
        id: UUID = UUID(),
        name: String = "",
        hostname: String = "",
        port: Int = 8000,
        isDefault: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.hostname = hostname
        self.port = port
        self.isDefault = isDefault
        self.createdAt = createdAt
    }
    
    public var formattedURLString: String {
        let cleanHost = ConnectionManager.sanitizeHost(hostname)
        return "http://\(cleanHost):\(port)/v1"
    }
    
    // MARK: - Keychain Secure API Key Storage
    
    public func fetchApiKey() async -> String {
        return await KeychainManager.shared.getPresetApiKey(for: id) ?? ""
    }
    
    public func saveApiKey(_ apiKey: String) async {
        try? await KeychainManager.shared.savePresetApiKey(apiKey, for: id)
    }
    
    public func deleteApiKey() async {
        try? await KeychainManager.shared.deletePresetApiKey(for: id)
    }
}
