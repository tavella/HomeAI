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
    public static let maxToolIterations: Int = 5
    
    public struct ActiveToolCallStatus: Equatable, Sendable {
        public let serverName: String?
        public let toolName: String
        public let arguments: String
        
        public init(serverName: String?, toolName: String, arguments: String) {
            self.serverName = serverName
            self.toolName = toolName
            self.arguments = arguments
        }
    }
    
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
    @Published public private(set) var userMessageSendCount: Int = 0
    @Published public var errorMessage: String? = nil
    @Published public var alertTitle: String = "Error"
    @Published public var showErrorAlert: Bool = false
    
    @Published public var isWebSearchActive: Bool = ConnectionManager.shared.isWebSearchEnabled
    @Published public var isSearchingWeb: Bool = false
    @Published public var webSearchStatus: String? = nil
    @Published public var activeToolCallStatus: ActiveToolCallStatus? = nil
    
    /// Maximum size allowed for individual file attachments (50 MB)
    private let maxAttachmentSizeBytes = 50 * 1024 * 1024
    
    private var currentTask: Task<Void, Never>? = nil
    private var stopObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    public let bgManager: BackgroundTaskManager
    
    private weak var activeSession: Conversation?
    private var activeModelContext: ModelContext?
    private var pendingStreamedText: String = ""
    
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
        userMessage.tokenCount = max(1, userMessage.effectiveTokenCount)
        
        session.addMessage(userMessage)
        session.updatedAt = Date()
        userMessageSendCount += 1
        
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
            userMessageSendCount += 1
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
            userMessageSendCount += 1
            generateResponse(for: session, modelContext: modelContext)
        }
    }
    
    public func startGeneration(in session: Conversation, modelContext: ModelContext) {
        self.pendingStreamedText = ""
        self.streamingResponseText = ""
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
        self.pendingStreamedText = ""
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
        let initialMessages = session.sortedMessages.filter { !$0.isFailed }
        let systemPrompt = session.systemPrompt
        let lastUserQuery = initialMessages.last(where: { $0.role == .user })?.content ?? ""
        let isWebSearchToolEnabled = self.isWebSearchActive || ConnectionManager.shared.isWebSearchEnabled
        let enabledMCPServers = self.fetchEnabledMCPServerSnapshots(from: modelContext)
        
        currentTask = Task {
            var searchGroundingJson: String? = nil
            
            defer {
                self.bgManager.end()
                connection.activeGeneratingSessionID = nil
                self.isSearchingWeb = false
                self.webSearchStatus = nil
                self.activeToolCallStatus = nil
                self.activeSession = nil
                self.activeModelContext = nil
            }
            
            do {
                let modelSettings = ConnectionManager.shared.settings(for: modelID)
                let mcpTools: [[String: Any]]
                if !enabledMCPServers.isEmpty {
                    mcpTools = await MCPClientManager.shared.prepareOpenAITools(for: enabledMCPServers)
                } else {
                    mcpTools = []
                }
                
                for iteration in 0...Self.maxToolIterations {
                    if Task.isCancelled { break }
                    
                    let loopMessages = session.sortedMessages.filter { !$0.isFailed }
                    if iteration == 0 {
                        let evaluation = HomeAIClient.evaluatePrompt(
                            messages: Array(loopMessages),
                            systemPrompt: systemPrompt,
                            model: modelID,
                            webSearchContext: nil,
                            modelSettings: modelSettings
                        )
                        AppLogger.chat.info("Pre-flight context evaluation: \(evaluation.totalTokens) prompt tokens vs \(evaluation.maxContext) max context (willExceed: \(evaluation.willExceed))")
                    }
                    
                    let canInvokeTools = iteration < Self.maxToolIterations
                    let eventStream = client.streamChatEvents(
                        messages: Array(loopMessages),
                        systemPrompt: systemPrompt,
                        model: modelID,
                        webSearchContext: nil,
                        modelSettings: modelSettings,
                        enableTools: canInvokeTools && isWebSearchToolEnabled,
                        additionalTools: canInvokeTools ? mcpTools : []
                    )
                    
                    var pendingToolCalls: [(id: String, name: String, arguments: String)] = []
                    var latestCompletionTokens: Int? = nil
                    self.pendingStreamedText = ""
                    var lastUIUpdate = ContinuousClock.now - .milliseconds(100)
                    let uiUpdateInterval: Duration = .milliseconds(32)
                    
                    for try await event in eventStream {
                        if Task.isCancelled { break }
                        switch event {
                        case .content(let token):
                            self.pendingStreamedText += token
                            let now = ContinuousClock.now
                            if self.streamingResponseText.isEmpty || (now - lastUIUpdate) >= uiUpdateInterval {
                                self.streamingResponseText = self.pendingStreamedText
                                lastUIUpdate = now
                            }
                        case .toolCall(let name, let arguments, let id):
                            let resolvedId = (id?.isEmpty == false) ? id! : "call_\(UUID().uuidString.prefix(8))"
                            pendingToolCalls.append((id: resolvedId, name: name, arguments: arguments))
                        case .usage(_, let completionTokens, _):
                            if completionTokens > 0 {
                                latestCompletionTokens = completionTokens
                            }
                        }
                    }
                    
                    if !self.pendingStreamedText.isEmpty && self.streamingResponseText != self.pendingStreamedText {
                        self.streamingResponseText = self.pendingStreamedText
                    }
                    
                    if Task.isCancelled { break }
                    
                    if pendingToolCalls.isEmpty {
                        let resolvedTokenCount = latestCompletionTokens
                            ?? max(1, HomeAIClient.estimateTokenCount(self.streamingResponseText))
                        let finalAssistantMessage = ChatMessage(
                            role: .assistant,
                            content: self.streamingResponseText,
                            timestamp: Date(),
                            isStreaming: false,
                            tokenCount: resolvedTokenCount,
                            status: "SENT",
                            groundingMetadataJson: searchGroundingJson
                        )
                        session.addMessage(finalAssistantMessage)
                        session.updatedAt = Date()
                        self.saveContext(modelContext)
                        break
                    }
                    
                    // Persist assistant tool_calls turn and execute each requested tool
                    let toolCallsPayload: [[String: Any]] = pendingToolCalls.map { tc in
                        [
                            "id": tc.id,
                            "type": "function",
                            "function": [
                                "name": tc.name,
                                "arguments": tc.arguments
                            ]
                        ]
                    }
                    let encodedToolCallsJson: String?
                    if let tcData = try? JSONSerialization.data(withJSONObject: toolCallsPayload) {
                        encodedToolCallsJson = String(data: tcData, encoding: .utf8)
                    } else {
                        encodedToolCallsJson = nil
                    }
                    
                    let estimatedToolTurnTokens = HomeAIClient.estimateTokenCount(self.streamingResponseText)
                        + HomeAIClient.estimateTokenCount(encodedToolCallsJson ?? "")
                    let assistantToolCallMessage = ChatMessage(
                        role: .assistant,
                        content: self.streamingResponseText,
                        timestamp: Date(),
                        isStreaming: false,
                        tokenCount: latestCompletionTokens ?? max(1, estimatedToolTurnTokens),
                        status: "SENT",
                        toolCallsJson: encodedToolCallsJson
                    )
                    session.addMessage(assistantToolCallMessage)
                    self.pendingStreamedText = ""
                    self.streamingResponseText = ""
                    self.saveContext(modelContext)
                    
                    for tc in pendingToolCalls {
                        if Task.isCancelled { break }
                        
                        let lowerName = tc.name.lowercased()
                        let isLegacyWebSearch = tc.name == "web_search" ||
                            (enabledMCPServers.isEmpty && (lowerName.contains("search") || lowerName.contains("web") || lowerName.contains("weather")))
                        
                        if isLegacyWebSearch {
                            self.isSearchingWeb = true
                            self.webSearchStatus = "\(modelID) is searching the web..."
                            
                            var query = lastUserQuery
                            if let data = tc.arguments.data(using: .utf8),
                               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                               let q = json["query"] as? String ?? json["location"] as? String {
                                query = q
                            } else if !tc.arguments.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !tc.arguments.hasPrefix("{") {
                                query = tc.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                            
                            let searchResult = await WebSearchService.shared.searchOrRetrieve(query: query)
                            if let sr = searchResult,
                               let metaData = try? JSONSerialization.data(withJSONObject: [
                                   "title": sr.summaryTitle,
                                   "urls": sr.sourceURLs,
                                   "isWeather": sr.isWeather
                               ]) {
                                searchGroundingJson = String(data: metaData, encoding: .utf8)
                            }
                            
                            let searchContent = searchResult?.formattedContext ?? "No web search results found."
                            let toolResultMsg = ChatMessage(
                                role: .tool,
                                content: searchContent,
                                timestamp: Date(),
                                isStreaming: false,
                                tokenCount: max(1, HomeAIClient.estimateTokenCount(searchContent)),
                                status: "SENT",
                                toolCallId: tc.id,
                                name: tc.name
                            )
                            session.addMessage(toolResultMsg)
                            self.isSearchingWeb = false
                            self.webSearchStatus = nil
                            self.saveContext(modelContext)
                        } else {
                            let info = MCPClientManager.shared.displayInfo(forExposedToolName: tc.name)
                            self.activeToolCallStatus = ActiveToolCallStatus(
                                serverName: info.serverName,
                                toolName: info.toolName,
                                arguments: tc.arguments
                            )
                            
                            let execResult = await MCPClientManager.shared.executeToolCall(
                                exposedName: tc.name,
                                argumentsJSON: tc.arguments,
                                enabledServers: enabledMCPServers
                            )
                            
                            let meta = MCPToolCallMetadata(
                                serverName: execResult.serverName,
                                rawToolName: execResult.rawToolName,
                                exposedToolName: execResult.exposedToolName,
                                arguments: tc.arguments,
                                isError: execResult.isError,
                                durationMs: execResult.durationMs
                            )
                            let metaJson = (try? JSONEncoder().encode(meta)).flatMap { String(data: $0, encoding: .utf8) }
                            
                            let toolResultMsg = ChatMessage(
                                role: .tool,
                                content: execResult.output,
                                timestamp: Date(),
                                isStreaming: false,
                                tokenCount: max(1, HomeAIClient.estimateTokenCount(execResult.output)),
                                status: "SENT",
                                groundingMetadataJson: metaJson,
                                toolCallId: tc.id,
                                name: tc.name
                            )
                            session.addMessage(toolResultMsg)
                            session.updatedAt = Date()
                            self.activeToolCallStatus = nil
                            self.saveContext(modelContext)
                        }
                    }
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
            self.pendingStreamedText = ""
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
        let committedText = !pendingStreamedText.isEmpty ? pendingStreamedText : streamingResponseText
        if isGenerating && !committedText.isEmpty, let session = activeSession, let context = activeModelContext {
            let partialMessage = ChatMessage(
                role: .assistant,
                content: committedText,
                timestamp: Date(),
                isStreaming: false,
                tokenCount: max(1, HomeAIClient.estimateTokenCount(committedText)),
                status: "SENT"
            )
            session.addMessage(partialMessage)
            session.updatedAt = Date()
            saveContext(context)
        }
        
        isGenerating = false
        pendingStreamedText = ""
        streamingResponseText = ""
        streamingMessageId = nil
        isSearchingWeb = false
        webSearchStatus = nil
        activeToolCallStatus = nil
        bgManager.end()
        ConnectionManager.shared.activeGeneratingSessionID = nil
        activeSession = nil
        activeModelContext = nil
    }
    
    private func fetchEnabledMCPServerSnapshots(from modelContext: ModelContext) -> [MCPServerSnapshot] {
        let entityName = String(describing: MCPServerConfig.self)
        guard modelContext.container.schema.entities.contains(where: { $0.name == entityName }) else {
            return []
        }
        let descriptor = FetchDescriptor<MCPServerConfig>()
        guard let configs = try? modelContext.fetch(descriptor) else {
            return []
        }
        return configs.filter(\.isEnabled).map { MCPServerSnapshot(from: $0) }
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
            ForEach(messages.filter { ($0.role == .user || $0.role == .assistant) && !$0.content.isEmpty }.suffix(3)) { msg in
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
