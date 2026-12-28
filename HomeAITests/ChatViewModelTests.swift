import XCTest
import SwiftData
import UIKit
@testable import HomeAI

@MainActor
final class ChatViewModelTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    var viewModel: ChatViewModel!
    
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
        viewModel = ChatViewModel()
        ConnectionManager.shared.activeGeneratingSessionID = nil
        ConnectionManager.shared.availableModels = [HomeAIModel(id: "test-model", isOmlxLoaded: true)]
        ConnectionManager.shared.selectedModelID = "test-model"
    }
    
    override func tearDownWithError() throws {
        viewModel?.stopGeneration()
        ConnectionManager.shared.activeGeneratingSessionID = nil
        viewModel = nil
        container = nil
        context = nil
    }
    
    func testAddAndRemoveAttachment() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10))
        let img = renderer.image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        
        viewModel.addImageAttachment(img, name: "test.jpg")
        XCTAssertEqual(viewModel.pendingAttachments.count, 1)
        XCTAssertEqual(viewModel.pendingAttachments.first?.fileName, "test.jpg")
        
        viewModel.removeAttachment(at: 0)
        XCTAssertTrue(viewModel.pendingAttachments.isEmpty)
    }
    
    private func createTestImage(color: UIColor = .blue) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20))
        return renderer.image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
    }
    
    func testAttachMultipleImagesUpToLimit() {
        XCTAssertEqual(ChatViewModel.maxImageAttachments, 5)
        for i in 1...5 {
            let success = viewModel.attachImage(createTestImage(), name: "photo_\(i).jpg")
            XCTAssertTrue(success, "Image \(i) should attach successfully")
            XCTAssertEqual(viewModel.pendingImages.count, i)
        }
        
        XCTAssertFalse(viewModel.showErrorAlert)
        XCTAssertNotNil(viewModel.pendingImageData)
        XCTAssertNotNil(viewModel.pendingImagePreview)
    }
    
    func testAttachMoreThanLimitRejectsAndAlerts() {
        for i in 1...5 {
            _ = viewModel.attachImage(createTestImage(), name: "photo_\(i).jpg")
        }
        XCTAssertEqual(viewModel.pendingImages.count, 5)
        
        let sixthSuccess = viewModel.attachImage(createTestImage(), name: "photo_6.jpg")
        XCTAssertFalse(sixthSuccess, "6th image must be rejected")
        XCTAssertEqual(viewModel.pendingImages.count, 5, "Pending images count must remain capped at 5")
        XCTAssertTrue(viewModel.showErrorAlert)
        XCTAssertEqual(viewModel.alertTitle, "Attachment Limit")
    }
    
    func testRemovePendingImageByIdAndIndex() {
        let img1 = createTestImage(color: .red)
        let img2 = createTestImage(color: .green)
        let img3 = createTestImage(color: .blue)
        
        viewModel.attachImage(img1, name: "img1.jpg")
        viewModel.attachImage(img2, name: "img2.jpg")
        viewModel.attachImage(img3, name: "img3.jpg")
        XCTAssertEqual(viewModel.pendingImages.count, 3)
        
        let targetId = viewModel.pendingImages[1].id
        viewModel.removePendingImage(id: targetId)
        XCTAssertEqual(viewModel.pendingImages.count, 2)
        XCTAssertFalse(viewModel.pendingImages.contains(where: { $0.id == targetId }))
        
        viewModel.removePendingImage(at: 0)
        XCTAssertEqual(viewModel.pendingImages.count, 1)
        
        viewModel.clearAllPendingImages()
        XCTAssertTrue(viewModel.pendingImages.isEmpty)
        XCTAssertNil(viewModel.pendingImageData)
        XCTAssertNil(viewModel.pendingImagePreview)
    }
    
    func testSendMessageWithMultipleImagesAttachesAllAndClears() {
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        for i in 1...4 {
            viewModel.attachImage(createTestImage(), name: "test_pic_\(i).jpg")
        }
        XCTAssertEqual(viewModel.pendingImages.count, 4)
        
        viewModel.inputText = "Here are 4 photos"
        viewModel.sendMessage(in: session, modelContext: context)
        
        XCTAssertTrue(viewModel.pendingImages.isEmpty)
        XCTAssertNil(viewModel.pendingImageData)
        XCTAssertEqual(session.sortedMessages.count, 1)
        
        let userMessage = session.sortedMessages.first!
        XCTAssertEqual(userMessage.content, "Here are 4 photos")
        XCTAssertNotNil(userMessage.imageData)
        
        let imageAttachments = userMessage.attachments.filter { $0.attachmentType == .image }
        XCTAssertEqual(imageAttachments.count, 4)
    }
    
    func testSendMessageUpdatesSessionAndClearsInput() {
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        viewModel.inputText = "Hello oMLX!"
        viewModel.sendMessage(in: session, modelContext: context)
        
        // Input text should be cleared
        XCTAssertEqual(viewModel.inputText, "")
        
        // Session title should auto-update from 'New Conversation'
        XCTAssertEqual(session.title, "Hello oMLX!")
        
        // User message should be in session, streaming assistant message is accumulated in ViewModel
        XCTAssertEqual(session.sortedMessages.count, 1)
        XCTAssertEqual(session.sortedMessages.first?.content, "Hello oMLX!")
        XCTAssertEqual(session.sortedMessages.first?.role, .user)
    }
    
    func testHandleEnterKeyWithoutShiftSendsMessage() {
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        viewModel.inputText = "Sending with Enter"
        viewModel.handleEnterKey(isShiftPressed: false, session: session, modelContext: context)
        
        // Input text should be cleared on send
        XCTAssertEqual(viewModel.inputText, "")
        // Session messages should contain user message
        XCTAssertEqual(session.sortedMessages.count, 1)
        XCTAssertEqual(session.sortedMessages.first?.content, "Sending with Enter")
    }
    
    func testHandleEnterKeyWithShiftInsertsNewline() {
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        viewModel.inputText = "First Line"
        viewModel.handleEnterKey(isShiftPressed: true, session: session, modelContext: context)
        
        // Input text should have newline appended and NOT be sent
        XCTAssertEqual(viewModel.inputText, "First Line\n")
        XCTAssertEqual(session.sortedMessages.count, 0)
    }
    
    func testHandleEnterKeyEmptyOrWhitespaceDoesNothing() {
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        viewModel.inputText = "   \n   "
        viewModel.handleEnterKey(isShiftPressed: false, session: session, modelContext: context)
        
        // Should not send empty/whitespace message
        XCTAssertEqual(session.sortedMessages.count, 0)
        XCTAssertEqual(viewModel.inputText, "   \n   ")
    }
    
    func testHandleEnterKeyWithAttachmentSendsEvenIfTextIsEmpty() {
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10))
        let img = renderer.image { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        viewModel.addImageAttachment(img, name: "photo.jpg")
        viewModel.inputText = ""
        
        viewModel.handleEnterKey(isShiftPressed: false, session: session, modelContext: context)
        
        // Attachment should be cleared and user message created
        XCTAssertTrue(viewModel.pendingAttachments.isEmpty)
        XCTAssertEqual(session.sortedMessages.count, 1)
    }
    
    func testRemoveAttachmentOutOfBoundsDoesNotCrash() {
        viewModel.removeAttachment(at: 10)
        XCTAssertTrue(viewModel.pendingAttachments.isEmpty)
    }
    
    func testAddDocumentAttachmentTextExtraction() {
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent("test_doc_\(UUID().uuidString).txt")
        try? "This is extracted document content.".data(using: .utf8)?.write(to: fileURL)
        
        viewModel.addDocumentAttachment(url: fileURL)
        
        XCTAssertEqual(viewModel.pendingAttachments.count, 1)
        XCTAssertEqual(viewModel.pendingAttachments.first?.attachmentType, .document)
        XCTAssertEqual(viewModel.pendingAttachments.first?.extractedText, "This is extracted document content.")
        
        try? FileManager.default.removeItem(at: fileURL)
    }
    
    func testSendMessageWhileGeneratingShowsErrorAlert() {
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        ConnectionManager.shared.activeGeneratingSessionID = UUID()
        
        viewModel.inputText = "Should be rejected while busy"
        viewModel.sendMessage(in: session, modelContext: context)
        
        XCTAssertTrue(viewModel.showErrorAlert)
        XCTAssertEqual(viewModel.errorMessage, "Please wait for the current response to finish generating.")
        XCTAssertEqual(session.sortedMessages.count, 0)
        
        ConnectionManager.shared.activeGeneratingSessionID = nil
    }
    
    func testGenerateResponseWithoutSelectedModelShowsError() {
        let savedModels = ConnectionManager.shared.availableModels
        let savedSelected = ConnectionManager.shared.selectedModelID
        defer {
            ConnectionManager.shared.availableModels = savedModels
            ConnectionManager.shared.selectedModelID = savedSelected
        }
        
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        ConnectionManager.shared.availableModels = []
        ConnectionManager.shared.selectedModelID = ""
        viewModel.generateResponse(for: session, modelContext: context)
        
        XCTAssertTrue(viewModel.showErrorAlert)
        XCTAssertTrue(viewModel.errorMessage?.contains("No model available") == true)
    }
    
    func testGenerateResponseDefaultsToActiveLoadedModel() {
        let savedModels = ConnectionManager.shared.availableModels
        let savedSelected = ConnectionManager.shared.selectedModelID
        defer {
            ConnectionManager.shared.availableModels = savedModels
            ConnectionManager.shared.selectedModelID = savedSelected
        }
        
        let session = ChatSession(title: "New Conversation", selectedModel: nil)
        context.insert(session)
        try? context.save()
        
        let loadedModel = HomeAIModel(id: "mlx-community/Qwen2.5-Coder-7B-Instruct-4bit", isOmlxLoaded: true)
        let unloadedModel = HomeAIModel(id: "mlx-community/Llama-3.2-3B-Instruct-4bit", isOmlxLoaded: false)
        ConnectionManager.shared.availableModels = [unloadedModel, loadedModel]
        ConnectionManager.shared.selectedModelID = "mlx-community/Llama-3.2-3B-Instruct-4bit"
        
        viewModel.generateResponse(for: session, modelContext: context)
        
        // Session selectedModel should have been dynamically updated to the loaded model
        XCTAssertEqual(session.selectedModel, "mlx-community/Qwen2.5-Coder-7B-Instruct-4bit")
    }
    
    func testTakeOverTheWorldDoesNotTriggerWebSearchEvenWhenToolIsEnabled() {
        let savedWebSearch = ConnectionManager.shared.isWebSearchEnabled
        defer {
            ConnectionManager.shared.isWebSearchEnabled = savedWebSearch
        }
        ConnectionManager.shared.isWebSearchEnabled = true
        viewModel.isWebSearchActive = true
        
        let query = "I want to take over the world"
        XCTAssertFalse(WebSearchService.shared.shouldPerformSearch(for: query))
        XCTAssertFalse(WebSearchService.shared.isExplicitSearchCommand(query))
        XCTAssertFalse(WebSearchService.shared.isInformationSeekingQuery(query))
        
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        viewModel.inputText = query
        viewModel.sendMessage(in: session, modelContext: context)
        
        XCTAssertEqual(session.sortedMessages.count, 1)
        XCTAssertEqual(session.sortedMessages.first?.role, .user)
    }
    
    func testHelloQwenDoesNotTriggerWebSearch() {
        let savedWebSearch = ConnectionManager.shared.isWebSearchEnabled
        defer {
            ConnectionManager.shared.isWebSearchEnabled = savedWebSearch
        }
        ConnectionManager.shared.isWebSearchEnabled = true
        viewModel.isWebSearchActive = true
        
        let query = "Hello Qwen"
        XCTAssertFalse(WebSearchService.shared.shouldPerformSearch(for: query))
        XCTAssertFalse(WebSearchService.shared.isExplicitSearchCommand(query))
        XCTAssertTrue(WebSearchService.shared.isConversationalQuery(query))
        
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        viewModel.inputText = query
        viewModel.sendMessage(in: session, modelContext: context)
        
        XCTAssertEqual(session.sortedMessages.count, 1)
        XCTAssertEqual(session.sortedMessages.first?.role, .user)
    }
    
    func testStopGenerationResetsAllStates() {
        viewModel.isGenerating = true
        viewModel.streamingMessageId = UUID()
        viewModel.isSearchingWeb = true
        viewModel.webSearchStatus = "Searching..."
        ConnectionManager.shared.activeGeneratingSessionID = UUID()
        
        viewModel.stopGeneration()
        
        XCTAssertFalse(viewModel.isGenerating)
        XCTAssertNil(viewModel.streamingMessageId)
        XCTAssertFalse(viewModel.isSearchingWeb)
        XCTAssertNil(viewModel.webSearchStatus)
        XCTAssertNil(ConnectionManager.shared.activeGeneratingSessionID)
    }
    
    func testStopActiveGenerationNotificationTriggersStop() async {
        viewModel.isGenerating = true
        ConnectionManager.shared.activeGeneratingSessionID = UUID()
        
        NotificationCenter.default.post(name: Notification.Name("StopActiveGeneration"), object: nil)
        
        // Allow MainActor task to process
        try? await Task.sleep(nanoseconds: 50_000_000)
        
        XCTAssertFalse(viewModel.isGenerating)
        XCTAssertNil(ConnectionManager.shared.activeGeneratingSessionID)
    }
    
    func testSaveSessionScreenshotGeneratesFile() {
        let session = ChatSession(title: "Preview Test")
        let msg = ChatMessage(role: .user, content: "Test message for screenshot")
        
        viewModel.saveSessionScreenshot(session: session, messages: [msg])
        
        if let path = session.screenshotPath {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(path)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            try? FileManager.default.removeItem(at: url)
        }
    }
    
    func testBackgroundTaskAssertionLifecycleDuringGeneration() {
        let mockProvider = MockBackgroundTaskProviderForVM()
        let customBgManager = BackgroundTaskManager(taskName: "VMTestTask", provider: mockProvider)
        let customVM = ChatViewModel(backgroundTaskManager: customBgManager)
        
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        XCTAssertFalse(customBgManager.isRunning)
        
        customVM.generateResponse(for: session, modelContext: context)
        
        XCTAssertTrue(customVM.isGenerating)
        XCTAssertTrue(customBgManager.isRunning, "ChatViewModel must assert an iOS background task when generation begins")
        XCTAssertEqual(mockProvider.beginCallCount, 1)
        
        customVM.stopGeneration()
        
        XCTAssertFalse(customVM.isGenerating)
        XCTAssertFalse(customBgManager.isRunning, "ChatViewModel must release the iOS background task when generation stops")
        XCTAssertEqual(mockProvider.endCallCount, 1)
    }
    
    func testBackgroundTaskExpirationPreservesPartialResponseAndCleansUp() {
        let mockProvider = MockBackgroundTaskProviderForVM()
        let customBgManager = BackgroundTaskManager(taskName: "VMTestTask", provider: mockProvider)
        let customVM = ChatViewModel(backgroundTaskManager: customBgManager)
        
        let session = ChatSession(title: "New Conversation")
        context.insert(session)
        try? context.save()
        
        customVM.generateResponse(for: session, modelContext: context)
        customVM.streamingResponseText = "Partial tokens received before expiration"
        
        // Trigger expiration directly from the background task manager
        customBgManager.handleExpiration()
        
        XCTAssertFalse(customVM.isGenerating, "Generation must cease on background task expiration")
        XCTAssertNil(ConnectionManager.shared.activeGeneratingSessionID)
        XCTAssertFalse(customBgManager.isRunning)
        
        // Check that the partial assistant message was preserved with status SENT
        let assistantMsg = session.sortedMessages.first(where: { $0.role == .assistant })
        XCTAssertNotNil(assistantMsg, "Partial message must be saved when background task time expires")
        XCTAssertEqual(assistantMsg?.content, "Partial tokens received before expiration")
        XCTAssertEqual(assistantMsg?.status, "SENT")
    }
    
    func testDidEnterBackgroundNotificationRenewsBackgroundTaskAssertion() {
        let mockProvider = MockBackgroundTaskProviderForVM()
        let customBgManager = BackgroundTaskManager(taskName: "VMTestTask", provider: mockProvider)
        let customVM = ChatViewModel(backgroundTaskManager: customBgManager)
        
        customVM.isGenerating = true
        
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        
        let exp = expectation(description: "Process background notification")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            exp.fulfill()
        }
        wait(for: [exp], timeout: 1.0)
        
        XCTAssertTrue(customBgManager.isRunning, "Entering background while generating must assert/renew background execution task")
        customVM.stopGeneration()
    }
    
    func testSendMessagePopulatesUserMessageTokenCount() {
        let session = ChatSession(title: "Token Check")
        context.insert(session)
        
        let initialSendCount = viewModel.userMessageSendCount
        viewModel.inputText = "Count the tokens in this user message please."
        viewModel.sendMessage(in: session, modelContext: context)
        
        XCTAssertEqual(viewModel.userMessageSendCount, initialSendCount + 1)
        XCTAssertEqual(session.sortedMessages.count, 1)
        let savedTokenCount = session.sortedMessages.first?.tokenCount ?? 0
        XCTAssertGreaterThan(savedTokenCount, 0)
        viewModel.stopGeneration()
    }
    
    func testStopGenerationCommitsFallbackStreamingResponseText() {
        let session = ChatSession(title: "Stop Commit Check")
        context.insert(session)
        
        viewModel.inputText = "Hello"
        viewModel.sendMessage(in: session, modelContext: context)
        viewModel.streamingResponseText = "Buffered partial reply"
        viewModel.stopGeneration()
        
        XCTAssertFalse(viewModel.isGenerating)
        XCTAssertEqual(viewModel.streamingResponseText, "")
        XCTAssertEqual(session.sortedMessages.last?.content, "Buffered partial reply")
    }
}

private final class MockBackgroundTaskProviderForVM: BackgroundTaskProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var nextID: Int = 500
    private(set) var activeIdentifiers: Set<UIBackgroundTaskIdentifier> = []
    private(set) var registeredHandlers: [UIBackgroundTaskIdentifier: () -> Void] = [:]
    private(set) var beginCallCount: Int = 0
    private(set) var endCallCount: Int = 0
    
    func beginBackgroundTask(withName name: String?, expirationHandler handler: (() -> Void)?) -> UIBackgroundTaskIdentifier {
        lock.lock()
        defer { lock.unlock() }
        beginCallCount += 1
        let id = UIBackgroundTaskIdentifier(rawValue: nextID)
        nextID += 1
        activeIdentifiers.insert(id)
        if let handler = handler {
            registeredHandlers[id] = handler
        }
        return id
    }
    
    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {
        lock.lock()
        defer { lock.unlock() }
        endCallCount += 1
        activeIdentifiers.remove(identifier)
        registeredHandlers.removeValue(forKey: identifier)
    }
}

