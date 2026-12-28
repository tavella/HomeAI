import Foundation
import SwiftData

/// Cross-platform conversation export/import.
///
/// Mirrors the Android `ExportPayload` schema (HomeAndI Phase 4.5, plan D1)
/// so iOS ↔ Android exports round-trip: epoch-millisecond timestamps,
/// attachment paths only (no file bytes), all sessions including trashed
/// ones, and import with exact-duplicate skip + UUID remapping on conflict.
/// `systemPrompt` is an iOS-only extra field (Android ignores unknown keys);
/// `systemPromptPresetId` stays nil so Android falls back to its legacy path.
public enum ExportFormat {
    public static let appName = "HomeAI"
    public static let version = 1
    public static let fileNamePrefix = "homeai-export"
}

public struct ExportedMessage: Codable {
    public var id: String
    public var role: String
    public var content: String
    public var attachmentPathsJson: String = "[]"
    public var timestamp: Int64
    public var status: String = "SENT"
    public var groundingMetadataJson: String? = nil
    public var toolCallId: String? = nil
    public var toolCallsJson: String? = nil
    public var name: String? = nil
}

public struct ExportedSession: Codable {
    public var id: String
    public var title: String
    public var modelName: String
    public var createdAt: Int64
    public var updatedAt: Int64
    public var screenshotPath: String? = nil
    public var isTrashed: Bool = false
    public var trashedAt: Int64? = nil
    public var systemPromptPresetId: String? = nil
    /// iOS-only extra: preserved so a re-import restores the persona text.
    public var systemPrompt: String? = nil
    public var messages: [ExportedMessage] = []
}

public struct ExportPayload: Codable {
    public var app: String = ExportFormat.appName
    public var version: Int = ExportFormat.version
    public var exportedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    public var sessions: [ExportedSession] = []
}

public struct ImportReport: Equatable {
    public var importedSessions: Int
    public var remappedSessions: Int
    public var skippedDuplicates: Int
    public var importedMessages: Int
}

public enum ExportImportError: LocalizedError {
    case invalidPayload(String)
    case unsupportedVersion(Int)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidPayload(let detail): return "Invalid export file: \(detail)"
        case .unsupportedVersion(let v): return "Export version \(v) is newer than supported (\(ExportFormat.version))"
        case .encodingFailed: return "Failed to encode export file."
        }
    }
}

public final class ConversationExportImport {
    public init() {}

    private func epochMillis(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970 * 1000)
    }

    private func dateFromMillis(_ millis: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(millis) / 1000.0)
    }

    // MARK: - Export

    public func exportToJSON(modelContext: ModelContext) throws -> String {
        let descriptor = FetchDescriptor<Conversation>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let conversations = try modelContext.fetch(descriptor)

        let sessions: [ExportedSession] = conversations.map { conversation in
            let messages: [ExportedMessage] = conversation.sortedMessages.map { message in
                ExportedMessage(
                    id: message.id.uuidString,
                    role: message.roleRaw,
                    content: message.content,
                    attachmentPathsJson: attachmentPathsJSON(for: message),
                    timestamp: epochMillis(message.timestamp),
                    status: message.status,
                    groundingMetadataJson: message.groundingMetadataJson,
                    toolCallId: message.toolCallId,
                    toolCallsJson: message.toolCallsJson,
                    name: message.name
                )
            }
            return ExportedSession(
                id: conversation.id.uuidString,
                title: conversation.title,
                modelName: conversation.selectedModel ?? "",
                createdAt: epochMillis(conversation.createdAt),
                updatedAt: epochMillis(conversation.updatedAt),
                screenshotPath: conversation.screenshotPath,
                isTrashed: conversation.isTrashed,
                trashedAt: conversation.trashedAt.map(epochMillis),
                systemPromptPresetId: nil,
                systemPrompt: conversation.systemPrompt,
                messages: messages
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(ExportPayload(sessions: sessions)),
              let json = String(data: data, encoding: .utf8) else {
            throw ExportImportError.encodingFailed
        }
        return json
    }

    /// Attachment file names only — bytes are not embedded (Android parity).
    private func attachmentPathsJSON(for message: ChatMessage) -> String {
        let names = message.attachments.map(\.fileName)
        guard let data = try? JSONSerialization.data(withJSONObject: names) else { return "[]" }
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    // MARK: - Import

    @discardableResult
    public func importFromJSON(_ json: String, modelContext: ModelContext) throws -> ImportReport {
        guard let data = json.data(using: .utf8) else {
            throw ExportImportError.invalidPayload("not valid UTF-8")
        }
        let payload: ExportPayload
        do {
            payload = try JSONDecoder().decode(ExportPayload.self, from: data)
        } catch {
            throw ExportImportError.invalidPayload(error.localizedDescription)
        }
        guard payload.version <= ExportFormat.version else {
            throw ExportImportError.unsupportedVersion(payload.version)
        }

        var imported = 0
        var remapped = 0
        var skipped = 0
        var messageCount = 0

        for session in payload.sessions {
            guard let sessionUUID = UUID(uuidString: session.id) else { continue }
            let existing = fetchConversation(id: sessionUUID, in: modelContext)

            if existing == nil {
                insertSession(session, id: sessionUUID, into: modelContext)
                imported += 1
                messageCount += session.messages.count
            } else if isExactDuplicate(existing!, session) {
                skipped += 1
            } else {
                insertSession(session, id: UUID(), into: modelContext)
                remapped += 1
                messageCount += session.messages.count
            }
        }

        try modelContext.save()
        return ImportReport(
            importedSessions: imported,
            remappedSessions: remapped,
            skippedDuplicates: skipped,
            importedMessages: messageCount
        )
    }

    private func fetchConversation(id: UUID, in modelContext: ModelContext) -> Conversation? {
        var descriptor = FetchDescriptor<Conversation>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    private func insertSession(_ session: ExportedSession, id: UUID, into modelContext: ModelContext) {
        let conversation = Conversation(
            id: id,
            title: session.title,
            createdAt: dateFromMillis(session.createdAt),
            updatedAt: dateFromMillis(session.updatedAt),
            systemPrompt: session.systemPrompt ?? "You are HomeAI, a helpful, private local AI assistant.",
            selectedModel: session.modelName.isEmpty ? nil : session.modelName,
            screenshotPath: session.screenshotPath,
            isTrashed: session.isTrashed,
            trashedAt: session.trashedAt.map(dateFromMillis),
            messages: []
        )
        modelContext.insert(conversation)

        // Insert in timestamp order so `addMessage` assigns matching sequenceIndex.
        for exported in session.messages.sorted(by: { $0.timestamp < $1.timestamp }) {
            let message = ChatMessage(
                id: UUID(uuidString: exported.id) ?? UUID(),
                role: MessageRole(rawValue: exported.role) ?? .user,
                content: exported.content,
                timestamp: dateFromMillis(exported.timestamp),
                status: exported.status,
                groundingMetadataJson: exported.groundingMetadataJson,
                toolCallId: exported.toolCallId,
                toolCallsJson: exported.toolCallsJson,
                name: exported.name,
                conversation: conversation
            )
            conversation.addMessage(message)
        }
    }

    private func isExactDuplicate(_ existing: Conversation, _ imported: ExportedSession) -> Bool {
        guard existing.title == imported.title,
              (existing.selectedModel ?? "") == imported.modelName,
              existing.isTrashed == imported.isTrashed,
              existing.trashedAt.map(epochMillis) == imported.trashedAt else {
            return false
        }
        let existingMessages = existing.sortedMessages
        guard existingMessages.count == imported.messages.count else { return false }
        let byId = Dictionary(uniqueKeysWithValues: existingMessages.map { ($0.id.uuidString, $0) })
        return imported.messages.allSatisfy { exported in
            guard let existingMessage = byId[exported.id] else { return false }
            return existingMessage.roleRaw == exported.role &&
                existingMessage.content == exported.content &&
                epochMillis(existingMessage.timestamp) == exported.timestamp
        }
    }
}
