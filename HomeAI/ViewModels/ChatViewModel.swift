import Foundation
import SwiftUI
import SwiftData

public struct PendingImageAttachment: Identifiable, Equatable {
    public let id: UUID
    public let image: UIImage
    public let data: Data
    public let fileName: String
    
    public init(id: UUID = UUID(), image: UIImage, data: Data, fileName: String = "photo.jpg") {
        self.id = id
        self.image = image
        self.data = data
        self.fileName = fileName
    }
}

@MainActor
public final class ChatViewModel: ObservableObject {
    public static let maxImageAttachments: Int = 5
    
    @Published public var inputText: String = ""
    @Published public var pendingAttachments: [MessageAttachment] = []
    @Published public var pendingImages: [PendingImageAttachment] = []
    
    public var pendingImageData: Data? {
        get { pendingImages.first?.data }
        set {
            if newValue == nil {
                pendingImages.removeAll()
            }
        }
    }
    
    public var pendingImagePreview: UIImage? {
        get { pendingImages.first?.image }
        set {
            if newValue == nil {
                pendingImages.removeAll()
            }
        }
    }
    
    @Published public var isGenerating: Bool = false
    @Published public var streamingResponseText: String = ""
    @Published public var streamingMessageId: UUID? = nil
    @Published public var errorMessage: String? = nil
    @Published public var alertTitle: String = "Error"
    @Published public var showErrorAlert: Bool = false
    
    @Published public var isWebSearchActive: Bool = ConnectionManager.shared.isWebSearchEnabled
    @Published public var isSearchingWeb: Bool = false
    @Published public var webSearchStatus: String? = nil
    
    /// Maximum size allowed for individual file attachments (50 MB)
    private let maxAttachmentSizeBytes = 50 * 1024 * 1024
    
    private var currentTask: Task<Void, Never>? = nil
    private var stopObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    public let bgManager: BackgroundTaskManager
    
    private weak var activeSession: Conversation?
    private var activeModelContext: ModelContext?
    
    public init(backgroundTaskManager: BackgroundTaskManager? = nil) {
        self.bgManager = backgroundTaskManager ?? BackgroundTaskManager()
        
        stopObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("StopActiveGeneration"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.stopGeneration()
            }
        }
        
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self = self else { return }
                if self.isGenerating {
                    AppLogger.chat.info("App entered background during active inference; renewing background task assertion.")
                    self.bgManager.renewIfActive { [weak self] in
                        if Thread.isMainThread {
                            self?.handleBackgroundExpiration()
                        } else {
                            DispatchQueue.main.sync {
                                self?.handleBackgroundExpiration()
                            }
                        }
                    }
                }
            }
        }
    }
    
    @MainActor
    public func handleBackgroundExpiration() {
        AppLogger.chat.warning("iOS background task time expiring for inference stream; stopping generation and saving partial response.")
        stopGeneration()
    }
    
    deinit {
        if let observer = stopObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let bgObserver = backgroundObserver {
            NotificationCenter.default.removeObserver(bgObserver)
        }
        bgManager.end()
    }
    
    @discardableResult
    public func attachImage(_ image: UIImage, name: String? = nil) -> Bool {
        guard pendingImages.count < Self.maxImageAttachments else {
            AppLogger.chat.warning("Maximum of \(Self.maxImageAttachments) images already attached.")
            self.alertTitle = "Attachment Limit"
            self.errorMessage = "You can attach up to \(Self.maxImageAttachments) photos per message."
            self.showErrorAlert = true
            return false
        }
        
        if let result = ImageProcessingHelper.processImage(image) {
            let fileName = name ?? "photo_\(pendingImages.count + 1).jpg"
            let item = PendingImageAttachment(image: result.image, data: result.data, fileName: fileName)
            self.pendingImages.append(item)
            AppLogger.chat.info("Attached image (\(self.pendingImages.count)/\(Self.maxImageAttachments)) downsampled to <=1568px and compressed to JPEG (\(result.data.count) bytes).")
            return true
        } else {
            AppLogger.chat.error("Failed to process image attachment.")
            self.alertTitle = "Image Error"
            self.errorMessage = "Failed to process the selected image."
            self.showErrorAlert = true
            return false
        }
    }
    
    public func removePendingImage(at index: Int) {
        guard pendingImages.indices.contains(index) else { return }
        pendingImages.remove(at: index)
    }
    
    public func removePendingImage(id: UUID) {
        pendingImages.removeAll { $0.id == id }
    }
    
    public func removePendingImage() {
        if !pendingImages.isEmpty {
            pendingImages.removeFirst()
        }
    }
    
    public func clearAllPendingImages() {
        pendingImages.removeAll()
    }
    
    public func addImageAttachment(_ image: UIImage, name: String = "photo.jpg") {
        if attachImage(image, name: name), let item = pendingImages.last {
            // Also keep in pendingAttachments for legacy UI components / tests
            let base64 = item.data.base64EncodedString()
            let attachment = MessageAttachment(
                fileName: name,
                attachmentType: .image,
                base64Data: base64,
                extractedText: nil,
                fileSize: item.data.count
            )
            pendingAttachments.append(attachment)
        }
    }
    
    public func addDocumentAttachment(url: URL) {
        let isSecurityScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isSecurityScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= maxAttachmentSizeBytes else {
                AppLogger.chat.warning("Rejected document attachment exceeding maximum file size limit.")
                self.alertTitle = "Attachment Error"
                self.errorMessage = "Document file size exceeds the 50 MB limit."
                self.showErrorAlert = true
                return
            }
            
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) ?? "[Binary file context omitted]"
            let attachment = MessageAttachment(
                fileName: url.lastPathComponent,
                attachmentType: .document,
                base64Data: nil,
                extractedText: text,
                fileSize: data.count
            )
            pendingAttachments.append(attachment)
            AppLogger.chat.info("Added document attachment.")
        } catch {
            AppLogger.chat.error("Failed to read document file: \(error.localizedDescription, privacy: .private)")
        }
    }
    
    public func addTextAttachment(text: String, fileName: String = "diagnostic_data.csv") {
        let cleanText = DiagnosticDataProcessor.cleanCSV(text: text)
        let size = cleanText.utf8.count
        let attachment = MessageAttachment(
            fileName: fileName,
            attachmentType: .document,
            base64Data: nil,
            extractedText: cleanText,
            fileSize: size
        )
        pendingAttachments.append(attachment)
        AppLogger.chat.info("Added text document attachment: \(fileName, privacy: .private)")
    }
    
    public func removeAttachment(at index: Int) {
        guard pendingAttachments.indices.contains(index) else { return }
        let removed = pendingAttachments.remove(at: index)
        if removed.attachmentType == .image {
            removePendingImage()
        }
    }
    
    private func saveContext(_ modelContext: ModelContext) {
        do {
            try modelContext.save()
        } catch {
            AppLogger.storage.error("Failed to save SwiftData model context: \(error.localizedDescription, privacy: .private)")
        }
    }
    
    public func sendMessage(in session: Conversation, modelContext: ModelContext) {
        guard ConnectionManager.shared.activeGeneratingSessionID == nil else {
            self.alertTitle = "Please Wait"
            self.errorMessage = "Please wait for the current response to finish generating."
            self.showErrorAlert = true
            return
        }
        
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !pendingAttachments.isEmpty || !pendingImages.isEmpty else { return }
        
        let docAttachments = pendingAttachments.filter { $0.attachmentType != .image }
        var allAttachments = docAttachments
        for pending in pendingImages {
            let attachment = MessageAttachment(
                fileName: pending.fileName,
                attachmentType: .image,
                base64Data: pending.data.base64EncodedString(),
                extractedText: nil,
                fileSize: pending.data.count
            )
            allAttachments.append(attachment)
        }
        
        let primaryImageData = pendingImages.first?.data
        
        let userMessage = ChatMessage(
            role: .user,
            content: text,
            timestamp: Date(),
            imageData: primaryImageData,
            attachments: allAttachments
        )
        
        session.addMessage(userMessage)
        session.updatedAt = Date()
        
        // Auto-generate session title if default
        if session.title == "New Conversation" && !text.isEmpty {
            let prefix = String(text.prefix(30))
            session.title = text.count > 30 ? "\(prefix)..." : prefix
        }
        
        // Clear input and pending attachments immediately
        inputText = ""
        pendingAttachments = []
        pendingImages = []
        
        saveContext(modelContext)
        
        // Trigger completion generation
        startGeneration(in: session, modelContext: modelContext)
    }
    
    public func retryMessage(_ message: ChatMessage, in session: Conversation, modelContext: ModelContext) {
        guard !isGenerating && ConnectionManager.shared.activeGeneratingSessionID == nil else {
            self.alertTitle = "Please Wait"
            self.errorMessage = "An active request is currently generating. Please wait for it to finish."
            self.showErrorAlert = true
            return
        }
        
        if message.role == .assistant {
            // Remove the failed assistant message and regenerate
            if let index = session.messages?.firstIndex(where: { $0.id == message.id }) {
                session.messages?.remove(at: index)
            }
            modelContext.delete(message)
            saveContext(modelContext)
            generateResponse(for: session, modelContext: modelContext)
        } else if message.role == .user {
            // If the message is a user message, check if there is an error assistant message directly following it
            let sorted = session.sortedMessages
            if let userIdx = sorted.firstIndex(where: { $0.id == message.id }),
               userIdx + 1 < sorted.count {
                let nextMsg = sorted[userIdx + 1]
                if nextMsg.role == .assistant && nextMsg.isFailed {
                    if let index = session.messages?.firstIndex(where: { $0.id == nextMsg.id }) {
                        session.messages?.remove(at: index)
                    }
                    modelContext.delete(nextMsg)
                    saveContext(modelContext)
                }
            }
            generateResponse(for: session, modelContext: modelContext)
        }
    }
    
    public func startGeneration(in session: Conversation, modelContext: ModelContext) {
        generateResponse(for: session, modelContext: modelContext)
    }
    
    public func generateResponse(for session: Conversation, modelContext: ModelContext) {
        let connection = ConnectionManager.shared
        
        let modelID: String
        if let sessionModel = session.selectedModel, !sessionModel.isEmpty {
            if connection.isModelCurrentlyLoaded(sessionModel) {
                modelID = sessionModel
            } else if let activeLoaded = connection.activeLoadedModelID, !activeLoaded.isEmpty {
                modelID = activeLoaded
                session.selectedModel = activeLoaded
                saveContext(modelContext)
            } else {
                modelID = sessionModel
            }
        } else {
            modelID = connection.defaultModelID
            if !modelID.isEmpty {
                session.selectedModel = modelID
                saveContext(modelContext)
            }
        }
        
        guard !modelID.isEmpty else {
            self.alertTitle = "Model Required"
            self.errorMessage = "No model available. Please ensure oMLX is running and connected."
            self.showErrorAlert = true
            return
        }
        
        guard connection.activeGeneratingSessionID == nil else {
            self.alertTitle = "Please Wait"
            self.errorMessage = "An active request is currently generating. Please wait for it to finish."
            self.showErrorAlert = true
            return
        }
        
        self.isGenerating = true
        self.streamingResponseText = ""
        let streamId = UUID()
        self.streamingMessageId = streamId
        connection.activeGeneratingSessionID = session.id
        self.activeSession = session
        self.activeModelContext = modelContext
        bgManager.begin { [weak self] in
            if Thread.isMainThread {
                self?.handleBackgroundExpiration()
            } else {
                DispatchQueue.main.sync {
                    self?.handleBackgroundExpiration()
                }
            }
        }
        
        let client = HomeAIClient()
        let messages = session.sortedMessages.filter { !$0.isFailed }
        let systemPrompt = session.systemPrompt
        let lastUserQuery = messages.last(where: { $0.role == .user })?.content ?? ""
        let isToolEnabled = self.isWebSearchActive || ConnectionManager.shared.isWebSearchEnabled
        
        currentTask = Task {
            var searchGroundingJson: String? = nil
            
            defer {
                self.bgManager.end()
                connection.activeGeneratingSessionID = nil
                self.isSearchingWeb = false
                self.webSearchStatus = nil
                self.activeSession = nil
                self.activeModelContext = nil
            }
            
            do {
                let modelSettings = ConnectionManager.shared.settings(for: modelID)
                
                let evaluation = HomeAIClient.evaluatePrompt(
                    messages: Array(messages),
                    systemPrompt: systemPrompt,
                    model: modelID,
                    webSearchContext: nil,
                    modelSettings: modelSettings
                )
                AppLogger.chat.info("Pre-flight context evaluation: \(evaluation.totalTokens) prompt tokens vs \(evaluation.maxContext) max context (willExceed: \(evaluation.willExceed))")
                
                let eventStream = client.streamChatEvents(
                    messages: Array(messages),
                    systemPrompt: systemPrompt,
                    model: modelID,
                    webSearchContext: nil,
                    modelSettings: modelSettings,
                    enableTools: isToolEnabled
                )
                
                for try await event in eventStream {
                    if Task.isCancelled { break }
                    switch event {
                    case .content(let token):
                        self.streamingResponseText += token
                    case .toolCall(let name, let arguments, _):
                        let lowerName = name.lowercased()
                        if lowerName.contains("search") || lowerName.contains("web") || lowerName.contains("weather") {
                            self.isSearchingWeb = true
                            self.webSearchStatus = "\(modelID) is searching the web..."
                            
                            var query = lastUserQuery
                            if let data = arguments.data(using: .utf8),
                               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                               let q = json["query"] as? String ?? json["location"] as? String {
                                query = q
                            } else if !arguments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !arguments.hasPrefix("{") {
                                query = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                            
                            if let searchResult = await WebSearchService.shared.searchOrRetrieve(query: query) {
                                if let metaData = try? JSONSerialization.data(withJSONObject: [
                                    "title": searchResult.summaryTitle,
                                    "urls": searchResult.sourceURLs,
                                    "isWeather": searchResult.isWeather
                                ]) {
                                    searchGroundingJson = String(data: metaData, encoding: .utf8)
                                }
                                
                                let continuationStream = client.streamChatCompletions(
                                    messages: Array(messages),
                                    systemPrompt: systemPrompt,
                                    model: modelID,
                                    webSearchContext: searchResult.formattedContext,
                                    modelSettings: modelSettings
                                )
                                for try await token in continuationStream {
                                    if Task.isCancelled { break }
                                    self.streamingResponseText += token
                                }
                            }
                            self.isSearchingWeb = false
                            self.webSearchStatus = nil
                        }
                    }
                }
                
                // Commit completed ChatMessage only after generation finishes
                if !Task.isCancelled {
                    let finalAssistantMessage = ChatMessage(
                        role: .assistant,
                        content: self.streamingResponseText,
                        timestamp: Date(),
                        isStreaming: false,
                        status: "SENT",
                        groundingMetadataJson: searchGroundingJson
                    )
                    session.addMessage(finalAssistantMessage)
                    session.updatedAt = Date()
                    self.saveContext(modelContext)
                }
            } catch {
                if !Task.isCancelled {
                    let errorText = self.streamingResponseText.isEmpty
                        ? "[Error generating response: \(error.localizedDescription)]"
                        : self.streamingResponseText
                    let failedMessage = ChatMessage(
                        role: .assistant,
                        content: errorText,
                        timestamp: Date(),
                        isStreaming: false,
                        status: "FAILED",
                        groundingMetadataJson: searchGroundingJson
                    )
                    session.addMessage(failedMessage)
                    session.updatedAt = Date()
                    if case HomeAIError.serverUnreachable = error {
                        self.alertTitle = "Connection Error"
                    } else if case HomeAIError.invalidURL = error {
                        self.alertTitle = "Connection Error"
                    } else {
                        self.alertTitle = "Generation Error"
                    }
                    self.errorMessage = error.localizedDescription
                    self.showErrorAlert = true
                    self.saveContext(modelContext)
                }
            }
            
            self.isGenerating = false
            self.streamingResponseText = ""
            self.streamingMessageId = nil
        }
    }
    
    public func handleEnterKey(isShiftPressed: Bool, session: Conversation, modelContext: ModelContext) {
        if isShiftPressed {
            inputText.append("\n")
        } else {
            let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty || !pendingAttachments.isEmpty || !pendingImages.isEmpty else {
                return
            }
            guard !isGenerating && ConnectionManager.shared.activeGeneratingSessionID == nil else {
                return
            }
            sendMessage(in: session, modelContext: modelContext)
        }
    }
    
    public func stopGeneration() {
        currentTask?.cancel()
        currentTask = nil
        
        // If generation is stopped while text was streamed, commit partial response
        if isGenerating && !streamingResponseText.isEmpty, let session = activeSession, let context = activeModelContext {
            let partialMessage = ChatMessage(
                role: .assistant,
                content: streamingResponseText,
                timestamp: Date(),
                isStreaming: false,
                status: "SENT"
            )
            session.addMessage(partialMessage)
            session.updatedAt = Date()
            saveContext(context)
        }
        
        isGenerating = false
        streamingResponseText = ""
        streamingMessageId = nil
        isSearchingWeb = false
        webSearchStatus = nil
        bgManager.end()
        ConnectionManager.shared.activeGeneratingSessionID = nil
        activeSession = nil
        activeModelContext = nil
    }
    
    public func saveSessionScreenshot(session: Conversation, messages: [ChatMessage]) {
        let theme = ConnectionManager.shared.appTheme
        let isDark = theme == "dark" || theme == "warm_navy"
        
        let bgColor: Color
        let titleColor: Color
        let snippetColor: Color
        let borderColor: Color
        if theme == "warm_navy" {
            bgColor = Color(red: 0.08, green: 0.11, blue: 0.18)
            titleColor = Color(red: 0.95, green: 0.92, blue: 0.88)
            snippetColor = Color(red: 0.75, green: 0.78, blue: 0.85)
            borderColor = Color.blue.opacity(0.3)
        } else if isDark {
            bgColor = Color(red: 0.07, green: 0.07, blue: 0.08)
            titleColor = .white
            snippetColor = Color(white: 0.7)
            borderColor = Color(white: 0.2)
        } else {
            bgColor = Color(red: 0.98, green: 0.98, blue: 0.99)
            titleColor = .black
            snippetColor = Color(white: 0.3)
            borderColor = Color(white: 0.85)
        }
        
        let summaryView = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .foregroundColor(.blue)
                    .font(.system(size: 14))
                Text(session.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(titleColor)
                    .lineLimit(1)
            }
            Divider()
            ForEach(messages.suffix(3)) { msg in
                Text(msg.content)
                    .font(.system(size: 12))
                    .foregroundColor(snippetColor)
                    .lineLimit(3)
                    .padding(.bottom, 4)
            }
            Spacer()
        }
        .padding(16)
        .frame(width: 300, height: 200)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(bgColor)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
        )
        .environment(\.colorScheme, isDark ? .dark : .light)
        
        let renderer = ImageRenderer(content: summaryView)
        renderer.scale = 2.0
        if let uiImage = renderer.uiImage {
            let fileName = "session_preview_\(session.id.uuidString).jpg"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
            if let data = uiImage.jpegData(compressionQuality: 0.8) {
                do {
                    try data.write(to: url, options: .completeFileProtection)
                    try? FileManager.default.setAttributes([
                        .protectionKey: FileProtectionType.complete
                    ], ofItemAtPath: url.path)
                    session.screenshotPath = fileName
                } catch {
                    AppLogger.storage.error("Failed to write preview: \(error.localizedDescription, privacy: .private)")
                }
            }
        }
    }
}
