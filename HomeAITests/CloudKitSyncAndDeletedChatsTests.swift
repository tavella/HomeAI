import XCTest
import SwiftData
import UIKit
@testable import HomeAI

@MainActor
final class CloudKitSyncAndDeletedChatsTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    
    override func setUpWithError() throws {
        let schema = Schema([
            Conversation.self,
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
    
    // MARK: - Schema Compliance Tests
    
    func testConversationDefaultValues() {
        let conversation = Conversation()
        XCTAssertFalse(conversation.id.uuidString.isEmpty)
        XCTAssertEqual(conversation.title, "New Conversation")
        XCTAssertEqual(conversation.systemPrompt, "You are HomeAI, a helpful, private local AI assistant.")
        XCTAssertFalse(conversation.isTrashed)
        XCTAssertNil(conversation.trashedAt)
        XCTAssertEqual(conversation.sortedMessages.count, 0)
    }
    
    func testChatMessageDefaultValues() {
        let message = ChatMessage()
        XCTAssertFalse(message.id.uuidString.isEmpty)
        XCTAssertEqual(message.role, .user)
        XCTAssertEqual(message.content, "")
        XCTAssertEqual(message.sequenceIndex, 0)
        XCTAssertFalse(message.isStreaming)
        XCTAssertEqual(message.status, "SENT")
        XCTAssertNil(message.imageData)
        XCTAssertNil(message.conversation)
    }
    
    func testDeterministicSequenceIndexTieBreaker() {
        let conversation = Conversation(title: "TieBreaker Test")
        context.insert(conversation)
        
        let fixedTimestamp = Date()
        
        // Create 3 messages with the EXACT same timestamp
        let msg0 = ChatMessage(role: .user, content: "First", timestamp: fixedTimestamp, sequenceIndex: 0)
        let msg1 = ChatMessage(role: .assistant, content: "Second", timestamp: fixedTimestamp, sequenceIndex: 1)
        let msg2 = ChatMessage(role: .user, content: "Third", timestamp: fixedTimestamp, sequenceIndex: 2)
        
        // Add to conversation in reverse order
        conversation.messages = [msg2, msg0, msg1]
        try? context.save()
        
        let sorted = conversation.sortedMessages
        XCTAssertEqual(sorted.count, 3)
        XCTAssertEqual(sorted[0].content, "First")
        XCTAssertEqual(sorted[0].sequenceIndex, 0)
        XCTAssertEqual(sorted[1].content, "Second")
        XCTAssertEqual(sorted[1].sequenceIndex, 1)
        XCTAssertEqual(sorted[2].content, "Third")
        XCTAssertEqual(sorted[2].sequenceIndex, 2)
    }
    
    func testAddMessageHelperAssignsSequenceIndex() {
        let conversation = Conversation(title: "AddMessage Test")
        context.insert(conversation)
        
        let msg1 = ChatMessage(role: .user, content: "One")
        let msg2 = ChatMessage(role: .assistant, content: "Two")
        
        conversation.addMessage(msg1)
        conversation.addMessage(msg2)
        try? context.save()
        
        XCTAssertEqual(msg1.sequenceIndex, 0)
        XCTAssertEqual(msg2.sequenceIndex, 1)
        XCTAssertEqual(msg1.conversation?.id, conversation.id)
        XCTAssertEqual(msg2.conversation?.id, conversation.id)
        XCTAssertEqual(conversation.sortedMessages.count, 2)
    }
    
    func testSlidingWindowContextBuilderLast20Messages() {
        let conversation = Conversation(title: "Payload Builder Test")
        context.insert(conversation)
        
        // Add 30 messages
        for i in 1...30 {
            let role: MessageRole = (i % 2 == 1) ? .user : .assistant
            let msg = ChatMessage(role: role, content: "Message \(i)", timestamp: Date().addingTimeInterval(Double(i)))
            conversation.addMessage(msg)
        }
        try? context.save()
        
        let payloads = conversation.buildPayloads(limit: 20)
        XCTAssertEqual(payloads.count, 20)
        
        // Should contain messages 11 through 30
        let firstContent = payloads.first?["content"] as? String
        let lastContent = payloads.last?["content"] as? String
        XCTAssertEqual(firstContent, "Message 11")
        XCTAssertEqual(lastContent, "Message 30")
    }
    
    func testContextBuilderWithMultimodalImageData() {
        let conversation = Conversation(title: "Multimodal Payload Test")
        context.insert(conversation)
        
        let fakeImageData = "HelloFakeImageData".data(using: .utf8)!
        let imageMessage = ChatMessage(
            role: .user,
            content: "Look at this picture",
            imageData: fakeImageData
        )
        conversation.addMessage(imageMessage)
        try? context.save()
        
        let payloads = conversation.buildPayloads(limit: 5)
        XCTAssertEqual(payloads.count, 1)
        
        let payload = payloads[0]
        XCTAssertEqual(payload["role"] as? String, "user")
        
        guard let contentParts = payload["content"] as? [[String: Any]] else {
            XCTFail("Content should be an array of parts for multimodal messages")
            return
        }
        
        XCTAssertEqual(contentParts.count, 2)
        XCTAssertEqual(contentParts[0]["type"] as? String, "text")
        XCTAssertEqual(contentParts[0]["text"] as? String, "Look at this picture")
        
        XCTAssertEqual(contentParts[1]["type"] as? String, "image_url")
        let imageUrlDict = contentParts[1]["image_url"] as? [String: Any]
        let urlString = imageUrlDict?["url"] as? String
        XCTAssertTrue(urlString?.hasPrefix("data:image/jpeg;base64,") == true)
    }
    
    // MARK: - ImageProcessingHelper Tests
    
    func testImageDownsamplingAndCompression() {
        // Create an oversized 2000x3000 test image
        let size = CGSize(width: 2000, height: 3000)
        let renderer = UIGraphicsImageRenderer(size: size)
        let largeImage = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        
        guard let result = ImageProcessingHelper.processImage(largeImage) else {
            XCTFail("Image processing failed")
            return
        }
        
        // Max dimension should be capped at 1568px
        XCTAssertLessThanOrEqual(result.image.size.width, 1568)
        XCTAssertLessThanOrEqual(result.image.size.height, 1568)
        XCTAssertEqual(result.image.size.height, 1568)
        
        // Data should be well under 1MB target
        XCTAssertLessThan(result.data.count, 1_000_000)
    }
    
    // MARK: - Deleted Chats & Auto-Purge Tests
    
    func testSoftDeletionAndRestore() {
        let conversation = Conversation(title: "Trash Me")
        context.insert(conversation)
        try? context.save()
        
        XCTAssertFalse(conversation.isTrashed)
        XCTAssertNil(conversation.trashedAt)
        
        // Move to trash
        conversation.isTrashed = true
        let trashDate = Date()
        conversation.trashedAt = trashDate
        try? context.save()
        
        XCTAssertTrue(conversation.isTrashed)
        XCTAssertEqual(conversation.trashedAt, trashDate)
        
        // Restore
        conversation.isTrashed = false
        conversation.trashedAt = nil
        try? context.save()
        
        XCTAssertFalse(conversation.isTrashed)
        XCTAssertNil(conversation.trashedAt)
    }
    
    func testPurgeExpiredTrashedChatsOlderThan30Days() throws {
        let calendar = Calendar.current
        
        // Active chat (should NOT be purged)
        let activeChat = Conversation(title: "Active Chat")
        context.insert(activeChat)
        
        // Trashed 10 days ago (should NOT be purged)
        let recentTrashed = Conversation(
            title: "Recently Trashed",
            isTrashed: true,
            trashedAt: calendar.date(byAdding: .day, value: -10, to: Date())
        )
        context.insert(recentTrashed)
        
        // Trashed 35 days ago (SHOULD be purged)
        let expiredTrashed = Conversation(
            title: "Old Expired Trashed",
            isTrashed: true,
            trashedAt: calendar.date(byAdding: .day, value: -35, to: Date())
        )
        context.insert(expiredTrashed)
        
        try context.save()
        
        // Run auto-purge
        HomeAIApp.purgeExpiredTrashedChats(modelContext: context)
        
        let allConversations = try context.fetch(FetchDescriptor<Conversation>())
        XCTAssertEqual(allConversations.count, 2)
        XCTAssertTrue(allConversations.contains(where: { $0.id == activeChat.id }))
        XCTAssertTrue(allConversations.contains(where: { $0.id == recentTrashed.id }))
        XCTAssertFalse(allConversations.contains(where: { $0.id == expiredTrashed.id }))
    }
    
    // MARK: - Streaming Thread-Safety & Accumulation Tests
    
    func testStreamingAccumulatorDoesNotMutateSwiftDataModelUntilFinished() {
        let viewModel = ChatViewModel()
        let conversation = Conversation(title: "Streaming Concurrency Test")
        context.insert(conversation)
        try? context.save()
        
        XCTAssertEqual(conversation.sortedMessages.count, 0)
        XCTAssertEqual(viewModel.streamingResponseText, "")
        
        // Simulate streaming chunks accumulating in @MainActor ViewModel property
        viewModel.isGenerating = true
        let chunk1 = "Hello "
        let chunk2 = "there, "
        let chunk3 = "human!"
        
        viewModel.streamingResponseText += chunk1
        viewModel.streamingResponseText += chunk2
        viewModel.streamingResponseText += chunk3
        
        // SwiftData model context MUST NOT have been mutated with token chunks
        XCTAssertEqual(conversation.sortedMessages.count, 0)
        XCTAssertEqual(viewModel.streamingResponseText, "Hello there, human!")
        
        // Only on final commit:
        let completedMessage = ChatMessage(
            role: .assistant,
            content: viewModel.streamingResponseText,
            timestamp: Date(),
            isStreaming: false
        )
        conversation.addMessage(completedMessage)
        conversation.updatedAt = Date()
        try? context.save()
        
        XCTAssertEqual(conversation.sortedMessages.count, 1)
        XCTAssertEqual(conversation.sortedMessages.first?.content, "Hello there, human!")
        XCTAssertEqual(conversation.sortedMessages.first?.isStreaming, false)
    }
    
    // MARK: - CloudKitSyncMonitor Tests
    
    func testCloudKitSyncMonitorDefaultState() {
        let monitor = CloudKitSyncMonitor.shared
        XCTAssertEqual(monitor.containerID, "iCloud.es.zombielawng.nom.HomeAIApp")
        XCTAssertFalse(monitor.isCheckingStatus)
    }
    
    func testCloudKitSyncMonitorInitializationFailure() {
        let monitor = CloudKitSyncMonitor.shared
        monitor.setInitializationResult(isCloudKit: false, error: "Mock CloudKit entitlement error")
        
        XCTAssertFalse(monitor.isUsingCloudKit)
        XCTAssertEqual(monitor.lastInitializationError, "Mock CloudKit entitlement error")
        XCTAssertEqual(monitor.accountStatusDescription, "Using Local Store (CloudKit disabled or failed to initialize)")
        XCTAssertFalse(monitor.isAccountAvailable)
    }
    
    func testCloudKitSyncMonitorInitializationSuccess() {
        let monitor = CloudKitSyncMonitor.shared
        monitor.setInitializationResult(isCloudKit: true, error: nil)
        
        XCTAssertTrue(monitor.isUsingCloudKit)
        XCTAssertNil(monitor.lastInitializationError)
    }
    
    func testCloudKitSyncMonitorCheckAccountStatusWhenDisabled() async {
        let monitor = CloudKitSyncMonitor.shared
        monitor.setInitializationResult(isCloudKit: false, error: nil)
        
        await monitor.checkAccountStatus()
        
        XCTAssertFalse(monitor.isUsingCloudKit)
        XCTAssertEqual(monitor.accountStatusDescription, "Using Local Store (CloudKit disabled or failed to initialize)")
        XCTAssertFalse(monitor.isAccountAvailable)
        XCTAssertFalse(monitor.isCheckingStatus)
    }
    
    // MARK: - CloudKit Schema & Constraints Strict Compliance Tests
    
    func testMessageAttachmentAndHostPresetDefaultValues() {
        let attachment = MessageAttachment()
        XCTAssertFalse(attachment.id.uuidString.isEmpty)
        XCTAssertEqual(attachment.fileName, "")
        XCTAssertEqual(attachment.fileTypeRaw, "document")
        XCTAssertEqual(attachment.fileSize, 0)
        XCTAssertNil(attachment.base64Data)
        XCTAssertNil(attachment.extractedText)
        XCTAssertNil(attachment.message)
        
        let preset = HostPreset()
        XCTAssertFalse(preset.id.uuidString.isEmpty)
        XCTAssertEqual(preset.name, "")
        XCTAssertEqual(preset.hostname, "")
        XCTAssertEqual(preset.port, 8000)
        XCTAssertFalse(preset.isDefault)
    }
    
    func testOptionalRelationshipsAllowNilOrEmpty() throws {
        // CloudKit requires all relationships to be optional:
        // Conversation.messages: [ChatMessage]? = []
        // ChatMessage.conversation: Conversation? = nil
        // ChatMessage.attachmentsRel: [MessageAttachment]? = []
        // MessageAttachment.message: ChatMessage? = nil
        
        let conv = Conversation(title: "Standalone Conversation")
        conv.messages = nil
        context.insert(conv)
        
        let msg = ChatMessage(role: .user, content: "Standalone Message")
        msg.conversation = nil
        msg.attachmentsRel = nil
        context.insert(msg)
        
        let attachment = MessageAttachment(fileName: "note.txt")
        attachment.message = nil
        context.insert(attachment)
        
        try context.save()
        
        XCTAssertTrue(conv.messages == nil || conv.messages?.isEmpty == true)
        XCTAssertEqual(conv.sortedMessages, []) // sortedMessages unwraps nil to empty array safely
        XCTAssertNil(msg.conversation)
        XCTAssertTrue(msg.attachmentsRel == nil || msg.attachmentsRel?.isEmpty == true)
        XCTAssertEqual(msg.attachments, [])
        XCTAssertNil(attachment.message)
    }
    
    func testNoUniqueConstraintsAllowDuplicatesWithoutConflict() throws {
        // CloudKit rejects @Attribute(.unique). Verify duplicate attribute values coexist without crashing.
        let conv1 = Conversation(title: "Duplicate Title")
        let conv2 = Conversation(title: "Duplicate Title")
        context.insert(conv1)
        context.insert(conv2)
        
        let preset1 = HostPreset(name: "Local", hostname: "127.0.0.1", port: 8000)
        let preset2 = HostPreset(name: "Local", hostname: "127.0.0.1", port: 8000)
        context.insert(preset1)
        context.insert(preset2)
        
        try context.save()
        
        let convs = try context.fetch(FetchDescriptor<Conversation>(predicate: #Predicate { $0.title == "Duplicate Title" }))
        XCTAssertEqual(convs.count, 2)
        
        let presets = try context.fetch(FetchDescriptor<HostPreset>(predicate: #Predicate { $0.hostname == "127.0.0.1" }))
        XCTAssertEqual(presets.count, 2)
    }
    
    func testOutOfOrderCloudKitMessagesAreDeterministicallySorted() {
        let conversation = Conversation(title: "Async CloudKit Arrival")
        context.insert(conversation)
        
        let baseTime = Date()
        let msg1 = ChatMessage(role: .user, content: "First", timestamp: baseTime.addingTimeInterval(10), sequenceIndex: 1)
        let msg2 = ChatMessage(role: .assistant, content: "Second", timestamp: baseTime.addingTimeInterval(20), sequenceIndex: 2)
        let msg3 = ChatMessage(role: .user, content: "Third", timestamp: baseTime.addingTimeInterval(30), sequenceIndex: 3)
        let msg4 = ChatMessage(role: .assistant, content: "Fourth", timestamp: baseTime.addingTimeInterval(40), sequenceIndex: 4)
        
        // CloudKit stores relationships as unordered sets, so messages can arrive in completely arbitrary order:
        conversation.messages = [msg3, msg1, msg4, msg2]
        try? context.save()
        
        let sorted = conversation.sortedMessages
        XCTAssertEqual(sorted.count, 4)
        XCTAssertEqual(sorted.map(\.content), ["First", "Second", "Third", "Fourth"])
    }
    
    func testCascadeDeleteRemovesAllAssociatedMessages() throws {
        let conversation = Conversation(title: "Cascade Test")
        context.insert(conversation)
        
        let msg1 = ChatMessage(role: .user, content: "Question")
        let msg2 = ChatMessage(role: .assistant, content: "Answer")
        conversation.addMessage(msg1)
        conversation.addMessage(msg2)
        
        let attachment = MessageAttachment(fileName: "test.pdf")
        attachment.message = msg1
        msg1.attachmentsRel = [attachment]
        context.insert(attachment)
        
        try context.save()
        
        let msgCountBefore = try context.fetch(FetchDescriptor<ChatMessage>()).count
        XCTAssertGreaterThanOrEqual(msgCountBefore, 2)
        
        // Delete conversation permanently (as done in DeletedChatsView "Delete Immediately" or "Delete All")
        context.delete(conversation)
        try context.save()
        
        let messagesAfter = try context.fetch(FetchDescriptor<ChatMessage>())
        XCTAssertFalse(messagesAfter.contains(where: { $0.id == msg1.id || $0.id == msg2.id }))
    }
    
    // MARK: - Deleted Chats Expiration & Partition Predicates Tests
    
    func testDeletedChatsViewDaysRemainingDescriptions() {
        let view = DeletedChatsView()
        let calendar = Calendar.current
        let now = Date()
        
        // Nil trashedAt fallback
        XCTAssertEqual(view.daysRemainingDescription(for: nil), "30 days left")
        
        // Trashed just now (30 days left)
        XCTAssertEqual(view.daysRemainingDescription(for: now), "30 days left")
        
        // Trashed 10 days ago (20 days left)
        let tenDaysAgo = calendar.date(byAdding: .day, value: -10, to: now)
        XCTAssertEqual(view.daysRemainingDescription(for: tenDaysAgo), "20 days left")
        
        // Trashed 29 days ago (1 day left)
        let twentyNineDaysAgo = calendar.date(byAdding: .day, value: -29, to: now)
        XCTAssertEqual(view.daysRemainingDescription(for: twentyNineDaysAgo), "1 day left")
        
        // Trashed 30 days ago (Expiring today)
        let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now)
        XCTAssertEqual(view.daysRemainingDescription(for: thirtyDaysAgo), "Expiring today")
    }
    
    func testDeletedChatsPredicatesStrictlyPartitionActiveAndTrashedChats() throws {
        let active1 = Conversation(title: "Active 1", isTrashed: false)
        let active2 = Conversation(title: "Active 2", isTrashed: false)
        let trashed1 = Conversation(title: "Trashed 1", isTrashed: true, trashedAt: Date())
        let trashed2 = Conversation(title: "Trashed 2", isTrashed: true, trashedAt: Date())
        
        context.insert(active1)
        context.insert(active2)
        context.insert(trashed1)
        context.insert(trashed2)
        try context.save()
        
        // Sidebar / Main Chat list query predicate
        let activeDescriptor = FetchDescriptor<Conversation>(
            predicate: #Predicate<Conversation> { !$0.isTrashed }
        )
        let activeFetched = try context.fetch(activeDescriptor)
        XCTAssertTrue(activeFetched.contains(where: { $0.id == active1.id }))
        XCTAssertTrue(activeFetched.contains(where: { $0.id == active2.id }))
        XCTAssertFalse(activeFetched.contains(where: { $0.id == trashed1.id }))
        XCTAssertFalse(activeFetched.contains(where: { $0.id == trashed2.id }))
        
        // DeletedChatsView query predicate
        let trashedDescriptor = FetchDescriptor<Conversation>(
            predicate: #Predicate<Conversation> { $0.isTrashed }
        )
        let trashedFetched = try context.fetch(trashedDescriptor)
        XCTAssertFalse(trashedFetched.contains(where: { $0.id == active1.id }))
        XCTAssertFalse(trashedFetched.contains(where: { $0.id == active2.id }))
        XCTAssertTrue(trashedFetched.contains(where: { $0.id == trashed1.id }))
        XCTAssertTrue(trashedFetched.contains(where: { $0.id == trashed2.id }))
    }
    
    func testPrivateCloudKitModelConfigurationInitializesValidSchema() {
        let schema = Schema([
            Conversation.self,
            ChatMessage.self,
            MessageAttachment.self,
            HostPreset.self,
            MCPServerConfig.self
        ])
        let config = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .private("iCloud.es.zombielawng.nom.HomeAIApp")
        )
        XCTAssertNotNil(config)
        XCTAssertEqual(config.schema, schema)
        XCTAssertTrue(config.isStoredInMemoryOnly)
    }
}
