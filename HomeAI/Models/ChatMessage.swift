import Foundation
import SwiftData

public enum MessageRole: String, Codable {
    case system
    case user
    case assistant
    case tool
}

public struct MCPToolCallMetadata: Codable, Equatable, Sendable {
    public let mcpTool: Bool
    public let serverName: String?
    public let rawToolName: String
    public let exposedToolName: String
    public let arguments: String
    public let isError: Bool
    public let durationMs: Int?
    
    public init(
        mcpTool: Bool = true,
        serverName: String?,
        rawToolName: String,
        exposedToolName: String,
        arguments: String,
        isError: Bool,
        durationMs: Int? = nil
    ) {
        self.mcpTool = mcpTool
        self.serverName = serverName
        self.rawToolName = rawToolName
        self.exposedToolName = exposedToolName
        self.arguments = arguments
        self.isError = isError
        self.durationMs = durationMs
    }
}

@Model
public final class ChatMessage: Identifiable {
    public var id: UUID = UUID()
    public var roleRaw: String = "user"
    public var content: String = ""
    public var timestamp: Date = Date()
    public var isStreaming: Bool = false
    public var tokenCount: Int? = nil
    public var sequenceIndex: Int = 0
    
    // Parity and tracking
    public var status: String = "SENT"
    public var groundingMetadataJson: String? = nil
    public var toolCallId: String? = nil
    public var toolCallsJson: String? = nil
    public var name: String? = nil
    
    // Multimodal Image Support (CKAsset via External Storage)
    @Attribute(.externalStorage) public var imageData: Data? = nil
    
    @Relationship(deleteRule: .cascade, inverse: \MessageAttachment.message)
    public var attachmentsRel: [MessageAttachment]? = []
    
    public var conversation: Conversation? = nil
    
    public var attachments: [MessageAttachment] {
        get { attachmentsRel ?? [] }
        set { attachmentsRel = newValue }
    }
    
    public var session: Conversation? {
        get { conversation }
        set { conversation = newValue }
    }
    
    public var role: MessageRole {
        get { MessageRole(rawValue: roleRaw) ?? .user }
        set { roleRaw = newValue.rawValue }
    }
    
    public var isFailed: Bool {
        status == "FAILED" || status == "ERROR" || (role == .assistant && content.hasPrefix("[Error generating response"))
    }
    
    /// Returns the stored API token count when available, falling back to a heuristic estimate for messages
    /// saved before server usage tracking or without a server usage payload.
    public var effectiveTokenCount: Int {
        if let tokenCount, tokenCount > 0 {
            return tokenCount
        }
        var total = HomeAIClient.estimateTokenCount(content)
        if let toolCallsJson, !toolCallsJson.isEmpty {
            total += HomeAIClient.estimateTokenCount(toolCallsJson)
        }
        let imageAttachmentCount = attachments.filter { $0.attachmentType == .image }.count
        let imageCount = imageAttachmentCount > 0 ? imageAttachmentCount : (imageData != nil ? 1 : 0)
        total += imageCount * 1000
        for att in attachments where att.attachmentType != .image {
            if let extracted = att.extractedText, !extracted.isEmpty {
                total += HomeAIClient.estimateTokenCount(extracted)
            }
        }
        return total
    }
    
    public var mcpToolMetadata: MCPToolCallMetadata? {
        guard role == .tool,
              let json = groundingMetadataJson,
              let data = json.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(MCPToolCallMetadata.self, from: data)
    }
    
    public init(
        id: UUID = UUID(),
        role: MessageRole = .user,
        content: String = "",
        timestamp: Date = Date(),
        isStreaming: Bool = false,
        tokenCount: Int? = nil,
        sequenceIndex: Int = 0,
        status: String = "SENT",
        groundingMetadataJson: String? = nil,
        toolCallId: String? = nil,
        toolCallsJson: String? = nil,
        name: String? = nil,
        imageData: Data? = nil,
        attachments: [MessageAttachment] = [],
        conversation: Conversation? = nil
    ) {
        self.id = id
        self.roleRaw = role.rawValue
        self.content = content
        self.timestamp = timestamp
        self.isStreaming = isStreaming
        self.tokenCount = tokenCount
        self.sequenceIndex = sequenceIndex
        self.status = status
        self.groundingMetadataJson = groundingMetadataJson
        self.toolCallId = toolCallId
        self.toolCallsJson = toolCallsJson
        self.name = name
        self.imageData = imageData
        self.attachmentsRel = attachments
        self.conversation = conversation
    }
}
