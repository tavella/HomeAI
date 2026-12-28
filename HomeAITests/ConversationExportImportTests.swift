import XCTest
import SwiftData
@testable import HomeAI

@MainActor
final class ConversationExportImportTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!

    override func setUpWithError() throws {
        let schema = Schema([
            ChatSession.self,
            ChatMessage.self,
            MessageAttachment.self,
            HostPreset.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [config])
        context = ModelContext(container)
    }

    override func tearDownWithError() throws {
        container = nil
        context = nil
    }

    private func seedConversation() -> Conversation {
        let conversation = Conversation(
            title: "Export Test",
            systemPrompt: "Be brief.",
            selectedModel: "test-model"
        )
        conversation.addMessage(ChatMessage(role: .user, content: "Hello"))
        conversation.addMessage(ChatMessage(role: .assistant, content: "Hi there!"))
        context.insert(conversation)
        try? context.save()
        return conversation
    }

    func testExportProducesAndroidCompatiblePayload() throws {
        seedConversation()
        let json = try ConversationExportImport().exportToJSON(modelContext: context)

        let payload = try JSONDecoder().decode(ExportPayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.version, ExportFormat.version)
        XCTAssertEqual(payload.sessions.count, 1)
        XCTAssertEqual(payload.sessions[0].title, "Export Test")
        XCTAssertEqual(payload.sessions[0].modelName, "test-model")
        XCTAssertEqual(payload.sessions[0].systemPrompt, "Be brief.")
        XCTAssertEqual(payload.sessions[0].messages.map(\.role), ["user", "assistant"])
        XCTAssertEqual(payload.sessions[0].messages.map(\.content), ["Hello", "Hi there!"])
        // Epoch-millisecond timestamps, matching the Android schema.
        XCTAssertGreaterThan(payload.sessions[0].createdAt, 1_000_000_000_000)
    }

    func testImportRoundTripsAndReImportIsSkippedAsDuplicate() throws {
        let original = seedConversation()
        let json = try ConversationExportImport().exportToJSON(modelContext: context)

        // Fresh container simulates importing into a different device.
        let schema = Schema([
            ChatSession.self,
            ChatMessage.self,
            MessageAttachment.self,
            HostPreset.self
        ])
        let fresh = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let freshContext = ModelContext(fresh)

        let report = try ConversationExportImport().importFromJSON(json, modelContext: freshContext)
        XCTAssertEqual(report.importedSessions, 1)
        XCTAssertEqual(report.importedMessages, 2)
        XCTAssertEqual(report.remappedSessions, 0)
        XCTAssertEqual(report.skippedDuplicates, 0)

        let imported = try freshContext.fetch(FetchDescriptor<Conversation>()).first!
        XCTAssertEqual(imported.id, original.id)
        XCTAssertEqual(imported.title, "Export Test")
        XCTAssertEqual(imported.selectedModel, "test-model")
        XCTAssertEqual(imported.systemPrompt, "Be brief.")
        XCTAssertEqual(imported.sortedMessages.map(\.content), ["Hello", "Hi there!"])

        // Re-importing the same file is an exact duplicate → skipped, no new rows.
        let second = try ConversationExportImport().importFromJSON(json, modelContext: freshContext)
        XCTAssertEqual(second.skippedDuplicates, 1)
        XCTAssertEqual(second.importedSessions, 0)
        XCTAssertEqual(try freshContext.fetch(FetchDescriptor<Conversation>()).count, 1)
    }

    func testImportRemapsUUIDsOnConflict() throws {
        let original = seedConversation()
        let json = try ConversationExportImport().exportToJSON(modelContext: context)

        // Same session id, different title → conflict → remapped import.
        original.title = "Renamed locally"
        try context.save()
        let report = try ConversationExportImport().importFromJSON(json, modelContext: context)
        XCTAssertEqual(report.remappedSessions, 1)
        XCTAssertEqual(report.importedSessions, 0)

        let all = try context.fetch(FetchDescriptor<Conversation>())
        XCTAssertEqual(all.count, 2)
        XCTAssertTrue(all.contains { $0.title == "Renamed locally" })
        XCTAssertTrue(all.contains { $0.title == "Export Test" })
    }

    func testImportRejectsNewerVersion() throws {
        var payload = ExportPayload()
        payload.version = ExportFormat.version + 1
        let data = try JSONEncoder().encode(payload)
        XCTAssertThrowsError(
            try ConversationExportImport().importFromJSON(String(data: data, encoding: .utf8)!, modelContext: context)
        ) { error in
            XCTAssertTrue(error is ExportImportError)
        }
    }
}
