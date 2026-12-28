import Foundation
import SwiftData

@Model
public final class Conversation: Identifiable {
    public var id: UUID = UUID()
    public var title: String = "New Conversation"
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var systemPrompt: String = "You are HomeAI, a helpful, private local AI assistant."
    public var selectedModel: String? = nil
    public var systemPromptTitle: String? = nil
    
    // Screenshot previews
    public var screenshotPath: String? = nil
    
    // Soft deletion for CloudKit cross-device sync
    public var isTrashed: Bool = false
    public var trashedAt: Date? = nil
    
    @Relationship(deleteRule: .cascade, inverse: \ChatMessage.conversation)
    public var messages: [ChatMessage]? = []
    
    public init(
        id: UUID = UUID(),
        title: String = "New Conversation",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        systemPrompt: String = "You are HomeAI, a helpful, private local AI assistant.",
        selectedModel: String? = nil,
        systemPromptTitle: String? = nil,
        screenshotPath: String? = nil,
        isTrashed: Bool = false,
        trashedAt: Date? = nil,
        messages: [ChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.systemPrompt = systemPrompt
        self.selectedModel = selectedModel
        self.systemPromptTitle = systemPromptTitle
        self.screenshotPath = screenshotPath
        self.isTrashed = isTrashed
        self.trashedAt = trashedAt
        self.messages = messages
    }
    
    @MainActor
    public var effectivePromptTitle: String {
        if let title = systemPromptTitle, !title.isEmpty {
            return title
        }
        if let match = ConnectionManager.shared.systemPromptPresets.first(where: { $0.promptText == systemPrompt }) {
            return match.name
        }
        return "HomeAI Default"
    }
    
    /// Unwraps `messages ?? []` and sorts ascending by `timestamp`,
    /// using `sequenceIndex` on `ChatMessage` as a deterministic tie-breaker.
    public var sortedMessages: [ChatMessage] {
        (messages ?? []).sorted {
            if $0.timestamp == $1.timestamp {
                return $0.sequenceIndex < $1.sequenceIndex
            }
            return $0.timestamp < $1.timestamp
        }
    }
    
    public var lastMessageSnippet: String {
        let visibleMessages = sortedMessages.filter {
            ($0.role == .user || $0.role == .assistant) &&
            !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard let lastMsg = visibleMessages.last ?? sortedMessages.last else { return "No messages yet" }
        return lastMsg.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    /// Helper to append a message with deterministic sequenceIndex and bidirectional relationship.
    public func addMessage(_ message: ChatMessage) {
        if messages == nil {
            messages = []
        }
        message.sequenceIndex = (messages?.count ?? 0)
        message.conversation = self
        messages?.append(message)
    }
    
    /// Sliding window context builder taking the last `limit` messages (default 20)
    /// and formatting both text and multimodal imageData (as base64 data URLs)
    /// matching OpenAI / oMLX specification.
    public func buildPayloads(limit: Int = 20) -> [[String: Any]] {
        let recent = Array(sortedMessages.suffix(limit))
        var payloads: [[String: Any]] = []
        
        for msg in recent {
            if msg.isFailed { continue }
            if msg.status == "FAILED" || msg.status == "ERROR" { continue }
            if msg.role == .assistant && msg.content.hasPrefix("[Error generating response") { continue }
            
            var messageDict: [String: Any] = [
                "role": msg.roleRaw
            ]
            
            if msg.role == .tool {
                if let toolCallId = msg.toolCallId, !toolCallId.isEmpty {
                    messageDict["tool_call_id"] = toolCallId
                }
                if let name = msg.name, !name.isEmpty {
                    messageDict["name"] = name
                }
                messageDict["content"] = msg.content
                payloads.append(messageDict)
                continue
            }
            
            if msg.role == .assistant,
               let toolCallsJson = msg.toolCallsJson,
               let tcData = toolCallsJson.data(using: .utf8),
               let toolCalls = try? JSONSerialization.jsonObject(with: tcData) as? [[String: Any]],
               !toolCalls.isEmpty {
                messageDict["tool_calls"] = toolCalls
            }
            
            var contentParts: [[String: Any]] = []
            if !msg.content.isEmpty {
                contentParts.append([
                    "type": "text",
                    "text": msg.content
                ])
            }
            
            let hasImageAttachments = msg.attachments.contains { $0.attachmentType == .image && $0.base64Data != nil }
            if !hasImageAttachments, let imgData = msg.imageData {
                let b64 = imgData.base64EncodedString()
                contentParts.append([
                    "type": "image_url",
                    "image_url": [
                        "url": "data:image/jpeg;base64,\(b64)"
                    ]
                ])
            }
            
            for att in msg.attachments {
                if att.attachmentType == .image, let b64 = att.base64Data {
                    contentParts.append([
                        "type": "image_url",
                        "image_url": [
                            "url": "data:image/jpeg;base64,\(b64)"
                        ]
                    ])
                } else if att.attachmentType == .document, let docText = att.extractedText {
                    contentParts.append([
                        "type": "text",
                        "text": "\n\n[Attachment: \(att.fileName)]\n\(docText)"
                    ])
                }
            }
            
            if !contentParts.isEmpty {
                if contentParts.count == 1 && contentParts[0]["type"] as? String == "text" {
                    messageDict["content"] = contentParts[0]["text"]
                } else {
                    messageDict["content"] = contentParts
                }
            } else {
                messageDict["content"] = msg.content
            }
            
            payloads.append(messageDict)
        }
        
        return payloads
    }
}

/// Backwards compatibility alias for existing views, view models, and tests.
public typealias ChatSession = Conversation
