import Foundation
import SwiftData

public enum MessageRole: String, Codable {
    case system
    case user
    case assistant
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
