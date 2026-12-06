import SwiftUI
import SwiftData

public struct ChatDetailView: View {
    @Bindable public var session: ChatSession
    public var targetMessageId: UUID? = nil
    public var onBack: (() -> Void)? = nil
    public var onToggleSidebar: (() -> Void)? = nil
    public var onNewChat: (() -> Void)? = nil
    public var onOpenSettings: (() -> Void)? = nil
    public var isSidebarCollapsed: Bool = false
    public var isLandscape: Bool? = nil
    @Binding public var showingInspector: Bool
    
    @StateObject private var viewModel = ChatViewModel()
    @ObservedObject private var connection = ConnectionManager.shared
    
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var selectedAttachmentForDetail: MessageAttachment? = nil
    @State private var flashingMessageId: UUID? = nil
    @State private var orientationChangeTrigger = false
    @State private var isPinnedToBottom: Bool = true
    @State private var isUserScrolling: Bool = false
    @State private var visibleMessageLimit: Int = 80
    
    @State private var isModelActionLoading = false
    @State private var loadingModelId: String? = nil
    @State private var modelToDelete: String? = nil
    @State private var showingDeleteConfirm = false
    @State private var showingModelSwitcher = false
    @State private var showingPromptSwitcher = false
    @State private var showingRenameAlert = false
    @State private var showingOverlayInspector = false
    @State private var renameTitle = ""
    
    public var isLandscapeOrientation: Bool {
        if let isLandscape = isLandscape {
            return isLandscape
        }
        if verticalSizeClass == .compact {
            return true
        }
        #if canImport(UIKit)
        if let windowScene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            if let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first,
               window.bounds.width > 0, window.bounds.height > 0 {
                return window.bounds.width > window.bounds.height
            }
            let bounds = windowScene.coordinateSpace.bounds
            if bounds.width > 0, bounds.height > 0 {
                return bounds.width > bounds.height
            }
            let orientation = windowScene.interfaceOrientation
            if orientation.isLandscape {
                return true
            } else if orientation.isPortrait {
                return false
            }
        }
        return false
        #else
        return false
        #endif
    }
    
    private var isDuoLandscape: Bool {
        DuoDeviceHelper.isDuoDevice && isLandscapeOrientation
    }

    /// In unfolded mode, show the sidebar toggle button.
    /// On iPhone Duo in landscape mode, the button is moved to the far right vertical bar.
    public var showsSidebarToggle: Bool {
        if isDuoLandscape {
            return false
        }
        return onToggleSidebar != nil
    }
    
    public init(
        session: ChatSession,
        targetMessageId: UUID? = nil,
        onBack: (() -> Void)? = nil,
        onToggleSidebar: (() -> Void)? = nil,
        onNewChat: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        isSidebarCollapsed: Bool = false,
        isLandscape: Bool? = nil,
        showingInspector: Binding<Bool> = .constant(false)
    ) {
        self.session = session
        self.targetMessageId = targetMessageId
        self.onBack = onBack
        self.onToggleSidebar = onToggleSidebar
        self.onNewChat = onNewChat
        self.onOpenSettings = onOpenSettings
        self.isSidebarCollapsed = isSidebarCollapsed
        self.isLandscape = isLandscape
        self._showingInspector = showingInspector
    }
    
    private func cleanModelName(_ modelId: String) -> String {
        if modelId.isEmpty { return "Select Model" }
        return modelId.components(separatedBy: "/").last ?? modelId
    }
    
    @ViewBuilder
    private func modelSelectorBadge(compact: Bool) -> some View {
        Button {
            showingModelSwitcher = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "cpu")
                    .font(.system(size: compact ? 10 : 12, weight: .semibold))
                    .foregroundColor(.blue)
                
                Text(cleanModelName(session.selectedModel ?? connection.defaultModelID))
                    .font(.system(size: compact ? 11 : 12.5, weight: .semibold))
                    .foregroundColor(Color.themeText)
                    .lineLimit(1)
                
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(Color.themeSecondaryText)
            }
            .padding(.horizontal, compact ? 8 : 12)
            .padding(.vertical, compact ? 4 : 6)
            .background(
                Capsule()
                    .fill(Color.blue.opacity(0.12))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.blue.opacity(0.28), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Select AI Model: \(session.selectedModel ?? connection.defaultModelID)")
    }
    
    @ViewBuilder
    private func promptRoleBadge(compact: Bool) -> some View {
        Button {
            showingPromptSwitcher = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "text.bubble")
                    .font(.system(size: compact ? 9 : 10))
                    .foregroundColor(Color.themeSecondaryText)
                
                Text(session.effectivePromptTitle)
                    .font(.system(size: compact ? 10 : 11, weight: .medium))
                    .foregroundColor(Color.themeSecondaryText)
                    .lineLimit(1)
                
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundColor(Color.themeSecondaryText.opacity(0.7))
            }
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, compact ? 4 : 5)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.04))
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ConversationSystemPromptButton")
        .accessibilityLabel("Select System Prompt: \(session.effectivePromptTitle)")
    }
    
    @ViewBuilder
    private var headerIsland: some View {
        HStack(spacing: 10) {
            // Navigation controls (Sidebar toggle in regular/unfolded mode, Back button in compact/folded mode)
            HStack(spacing: 8) {
                if showsSidebarToggle, let onToggleSidebar = onToggleSidebar {
                    Button {
                        onToggleSidebar()
                    } label: {
                        Image(systemName: isSidebarCollapsed ? "sidebar.left" : "sidebar.leading")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Color.themeText)
                    }
                    .glassButtonStyle()
                    .accessibilityLabel(isSidebarCollapsed ? "Expand sidebar" : "Collapse sidebar")
                    .accessibilityIdentifier("ToggleSidebarButton")
                }
                
                if horizontalSizeClass == .compact {
                    Button {
                        if let onBack = onBack {
                            onBack()
                        } else {
                            dismiss()
                        }
                    } label: {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Color.themeText)
                    }
                    .glassButtonStyle()
                    .accessibilityLabel("Back to conversations")
                    .accessibilityIdentifier("BackToConversationsButton")
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            
            // Conversation Title on line 1, Model & Prompt selectors on line 2
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(session.title.isEmpty ? "New Conversation" : session.title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Color.themeText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    
                    Spacer(minLength: 4)
                    
                    Button {
                        renameTitle = session.title
                        showingRenameAlert = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color.themeSecondaryText)
                            .padding(6)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rename conversation")
                    .accessibilityIdentifier("RenameConversationHeaderButton")
                    .fixedSize(horizontal: true, vertical: false)
                    
                    if !isLandscapeOrientation && horizontalSizeClass == .regular {
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                showingInspector.toggle()
                                showingOverlayInspector = showingInspector
                            }
                        } label: {
                            Image(systemName: (showingInspector || showingOverlayInspector) ? "sidebar.trailing" : "sidebar.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor((showingInspector || showingOverlayInspector) ? .blue : Color.themeSecondaryText)
                                .padding(6)
                                .background(Circle().fill(Color.primary.opacity(0.06)))
                                .frame(minWidth: 32, minHeight: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel((showingInspector || showingOverlayInspector) ? "Hide Session Inspector" : "Show Session Inspector")
                        .accessibilityIdentifier("ToggleInspectorHeaderButton")
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .frame(maxWidth: .infinity)
                
                HStack(spacing: 8) {
                    modelSelectorBadge(compact: horizontalSizeClass == .compact)
                    promptRoleBadge(compact: horizontalSizeClass == .compact)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.themeSurface.opacity(0.85))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
        )
        .padding(.horizontal, horizontalSizeClass == .regular ? 16 : 12)
        .padding(.top, 4)
    }
    
    public var body: some View {
        GeometryReader { geo in
            let isWideDetail = horizontalSizeClass == .regular && geo.size.width >= 500
            let showInlineInspector = isWideDetail && showingInspector
            let showOverlayInspector = horizontalSizeClass == .regular && !isWideDetail && showingOverlayInspector
            
            HStack(spacing: 0) {
                // Primary Chat Column
                VStack(spacing: 0) {
                    // Header Island
                    headerIsland
                    
                    // Connection Status Banner
                    if !connection.isConnected {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.yellow)
                            Text("Inference Server Disconnected")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundColor(.themeText)
                            Spacer()
                            Button("Reconnect") {
                                Task { await connection.testConnectionAndFetchModels() }
                            }
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundColor(.blue)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.yellow.opacity(0.12))
                        .cornerRadius(10)
                        .padding(.horizontal, horizontalSizeClass == .regular ? 16 : 12)
                        .padding(.top, 6)
                        .padding(.bottom, 4)
                    }
                    
                    // Messages Scroll View
                    ScrollViewReader { proxy in
                        setupScrollBehaviors(proxy: proxy)
                            .overlay(alignment: .bottomTrailing) {
                                if !isPinnedToBottom && !session.sortedMessages.isEmpty {
                                    Button {
                                        isPinnedToBottom = true
                                        scrollToBottom(proxy: proxy, animated: true)
                                    } label: {
                                        Image(systemName: "arrow.down")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundColor(Color.themeText)
                                            .frame(width: 36, height: 36)
                                    }
                                    .glassButtonStyle()
                                    .padding(.trailing, 16)
                                    .padding(.bottom, 12)
                                    .accessibilityLabel("Scroll to bottom")
                                    .accessibilityIdentifier("ScrollToBottomButton")
                                    .transition(.scale.combined(with: .opacity))
                                }
                            }
                    }
                    
                    // Inline processing warning if another session is generating
                    if let activeGenID = connection.activeGeneratingSessionID, activeGenID != session.id {
                        HStack(spacing: 8) {
                            ProgressView()
                                .tint(.blue)
                            Text("Another conversation is processing. Please wait until it has finished or manually stop it.")
                                .font(.footnote)
                                .foregroundColor(.themeSecondaryText)
                            Spacer()
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 10)
                        .background(Color.themeSurface.opacity(0.95))
                        .overlay(
                            Rectangle()
                                .frame(height: 1)
                                .foregroundColor(Color.primary.opacity(0.1)),
                            alignment: .top
                        )
                    }
                    
                    // Input Bar
                    InputBarView(viewModel: viewModel, session: session)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                
                // Secondary Side-Screen Context / Inspector Column in wide unfolded mode
                if showInlineInspector {
                    Divider()
                        .overlay(Color.primary.opacity(0.08))
                    
                    ChatInspectorView(
                        session: session,
                        streamingText: viewModel.isGenerating ? viewModel.streamingResponseText : "",
                        onSwitchModel: { showingModelSwitcher = true },
                        onSwitchPrompt: { showingPromptSwitcher = true },
                        onRename: {
                            renameTitle = session.title
                            showingRenameAlert = true
                        },
                        onNewChat: onNewChat,
                        onOpenSettings: onOpenSettings,
                        onClose: {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                showingInspector = false
                                showingOverlayInspector = false
                            }
                        }
                    )
                    .frame(width: min(220, max(200, geo.size.width * 0.32)))
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .overlay(alignment: .trailing) {
                if showOverlayInspector {
                    HStack(spacing: 0) {
                        Color.black.opacity(0.18)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    showingOverlayInspector = false
                                }
                            }
                        
                        ChatInspectorView(
                            session: session,
                            streamingText: viewModel.isGenerating ? viewModel.streamingResponseText : "",
                            onSwitchModel: { showingModelSwitcher = true },
                            onSwitchPrompt: { showingPromptSwitcher = true },
                            onRename: {
                                renameTitle = session.title
                                showingRenameAlert = true
                            },
                            onNewChat: onNewChat,
                            onOpenSettings: onOpenSettings,
                            onClose: {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    showingOverlayInspector = false
                                    showingInspector = false
                                }
                            }
                        )
                        .frame(width: min(240, max(210, geo.size.width * 0.68)))
                        .background(Color.themeBackground)
                        .overlay(
                            Rectangle()
                                .frame(width: 1)
                                .foregroundColor(Color.primary.opacity(0.12)),
                            alignment: .leading
                        )
                        .shadow(color: Color.black.opacity(0.25), radius: 14, x: -4, y: 0)
                    }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .background(Color.themeBackground.ignoresSafeArea())
        .modifier(
            AdaptiveVerticalBarModifier(
                onToggleSidebar: onToggleSidebar,
                onNewChat: onNewChat,
                onSwitchModel: { showingModelSwitcher = true },
                onOpenSettings: onOpenSettings,
                onToggleInspector: {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        showingInspector.toggle()
                        showingOverlayInspector = showingInspector
                    }
                },
                isInspectorVisible: showingInspector || showingOverlayInspector,
                isSidebarCollapsed: isSidebarCollapsed,
                isRegularWidth: horizontalSizeClass == .regular
            )
        )
        .overlay(alignment: .leading) {
            if horizontalSizeClass == .compact {
                Color.clear
                    .frame(width: 24)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 20, coordinateSpace: .local)
                            .onEnded { value in
                                if value.translation.width > 40, abs(value.translation.width) > abs(value.translation.height) * 1.2 {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    if let onBack = onBack {
                                        onBack()
                                    } else {
                                        dismiss()
                                    }
                                }
                            }
                    )
            }
        }
        .sheet(item: $selectedAttachmentForDetail) { attachment in
            AttachmentDetailView(attachment: attachment)
        }
        .sheet(isPresented: $showingModelSwitcher) {
            ModelSwitcherSheetView(
                session: session,
                loadingModelId: loadingModelId,
                onAction: { modelId, shouldLoad in
                    loadingModelId = modelId
                    if shouldLoad {
                        await loadModel(modelId)
                    } else {
                        await unloadModel(modelId)
                    }
                    loadingModelId = nil
                }
            )
        }
        .sheet(isPresented: $showingPromptSwitcher) {
            SystemPromptSwitcherSheetView(session: session)
        }
        .alert(viewModel.alertTitle, isPresented: $viewModel.showErrorAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "An error occurred.")
        }
        .alert("Delete Model", isPresented: $showingDeleteConfirm) {
            Button("Delete", role: .destructive) {
                if let modelId = modelToDelete {
                    Task { await deleteModel(modelId) }
                }
            }
            Button("Cancel", role: .cancel) {
                modelToDelete = nil
            }
        } message: {
            if let modelId = modelToDelete {
                Text("Are you sure you want to permanently delete \(modelId)? This action cannot be undone.")
            } else {
                Text("Are you sure you want to permanently delete this model?")
            }
        }
        .alert("Rename Conversation", isPresented: $showingRenameAlert) {
            TextField("Conversation Title", text: $renameTitle)
            Button("Save") {
                let trimmed = renameTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                session.title = trimmed.isEmpty ? "New Conversation" : trimmed
                session.updatedAt = Date()
                try? modelContext.save()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a new title for this conversation.")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            orientationChangeTrigger.toggle()
        }
        .onDisappear {
            if connection.isScreenshotsEnabled {
                viewModel.saveSessionScreenshot(session: session, messages: session.sortedMessages)
            }
        }
    }
    
    // MARK: - Empty Conversation Adaptive Multi-Column Dashboard
    
    @ViewBuilder
    private var emptyConversationDashboard: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.blue)
                    .padding(.top, 18)
                
                Text("Start Chatting with HomeAI")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(Color.themeText)
                
                Text("Select a quick prompt below or type your own message to begin.")
                    .font(.subheadline)
                    .foregroundColor(Color.themeSecondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: horizontalSizeClass == .regular ? 190 : 240), spacing: 12)],
                spacing: 12
            ) {
                starterPromptCard(
                    icon: "chevron.left.forwardslash.chevron.right",
                    title: "Code & Architecture",
                    subtitle: "Review Swift concurrency, UI layouts, or debug an issue",
                    tint: .blue,
                    prompt: "Help me review a SwiftUI architecture for a multi-column foldable device layout."
                )
                
                starterPromptCard(
                    icon: "doc.text.magnifyingglass",
                    title: "Summarize & Analyze",
                    subtitle: "Extract key findings and action items from notes or docs",
                    tint: .purple,
                    prompt: "Summarize the key points and action items from the following text:\n\n"
                )
                
                starterPromptCard(
                    icon: "lightbulb.max.fill",
                    title: "Brainstorm Strategy",
                    subtitle: "Outline project milestones, trade-offs, and next steps",
                    tint: .orange,
                    prompt: "Let's outline a technical roadmap and risk analysis for our upcoming release."
                )
                
                starterPromptCard(
                    icon: "cpu.fill",
                    title: "System Diagnostics",
                    subtitle: "Inspect logs, performance metrics, or local model settings",
                    tint: .green,
                    prompt: "Analyze these system metrics and suggest performance optimizations:"
                )
            }
            .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
        }
        .padding(.vertical, 12)
    }
    
    @ViewBuilder
    private func starterPromptCard(
        icon: String,
        title: String,
        subtitle: String,
        tint: Color,
        prompt: String
    ) -> some View {
        Button {
            viewModel.inputText = prompt
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(tint)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(tint.opacity(0.15)))
                    
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color.themeText)
                        .lineLimit(1)
                    
                    Spacer(minLength: 0)
                    
                    Image(systemName: "arrow.up.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color.themeSecondaryText)
                }
                
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(Color.themeSecondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlass(cornerRadius: 16, strokeOpacity: 0.65, isInteractive: true, tint: tint)
        }
        .buttonStyle(.plain)
    }
    
    @ViewBuilder
    private func messagesScrollView() -> some View {
        let allMessages = session.sortedMessages
        ScrollView {
            if allMessages.isEmpty && !viewModel.isGenerating {
                emptyConversationDashboard
            } else {
                let displayedMessages: ArraySlice<ChatMessage> = {
                    if let targetId = targetMessageId,
                       let targetIdx = allMessages.firstIndex(where: { $0.id == targetId }) {
                        let startIdx = min(targetIdx, max(0, allMessages.count - visibleMessageLimit))
                        return allMessages[startIdx...]
                    }
                    return allMessages.suffix(visibleMessageLimit)
                }()
                let hiddenCount = allMessages.count - displayedMessages.count
                
                VStack(spacing: 12) {
                    if hiddenCount > 0 {
                        Button {
                            visibleMessageLimit += 80
                        } label: {
                            Text("Load earlier messages (\(hiddenCount))")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.blue)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.blue.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                    }
                    
                    ForEach(displayedMessages) { message in
                        if message.role == .tool {
                            ToolCallStatusPillView(message: message)
                                .id(message.id)
                        } else if message.role == .assistant &&
                                    message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                                    message.toolCallsJson != nil &&
                                    !message.isStreaming {
                            EmptyView()
                        } else {
                            HistoricalMessageBubbleRow(
                                message: message,
                                modelName: session.selectedModel ?? connection.defaultModelID,
                                isHighlighted: flashingMessageId == message.id,
                                onTapAttachment: { attachment in
                                    selectedAttachmentForDetail = attachment
                                },
                                onRetry: {
                                    viewModel.retryMessage(message, in: session, modelContext: modelContext)
                                }
                            )
                            .equatable()
                            .id(message.id)
                        }
                    }
                    
                    if viewModel.isGenerating {
                        if let activeTool = viewModel.activeToolCallStatus {
                            ToolCallStatusPillView(activeStatus: activeTool)
                                .id("activeToolCallPill")
                        }
                        
                        if !viewModel.streamingResponseText.isEmpty {
                            StreamingAssistantBubbleView(content: viewModel.streamingResponseText)
                                .equatable()
                                .id("streamingAssistantBubble")
                        } else {
                            HStack(spacing: 8) {
                                TypingIndicatorView()
                                if viewModel.isSearchingWeb {
                                    Text(viewModel.webSearchStatus ?? "Searching web...")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .id("streamingTypingIndicator")
                        }
                    }
                    
                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: 1, maxHeight: 1)
                        .id("chatBottomAnchor")
                }
                .padding(.horizontal, horizontalSizeClass == .regular ? 18 : 14)
                .padding(.vertical, 16)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
    
    private func setupScrollBehaviors(proxy: ScrollViewProxy) -> some View {
        messagesScrollView()
            .modifier(
                NativeChatScrollModifier(
                    isPinnedToBottom: $isPinnedToBottom,
                    isUserScrolling: $isUserScrolling,
                    hasTargetMessage: targetMessageId != nil,
                    streamingResponseText: viewModel.streamingResponseText,
                    onScrollToBottom: {
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                )
            )
            .onChange(of: viewModel.userMessageSendCount) { _, _ in
                isPinnedToBottom = true
                DispatchQueue.main.async {
                    scrollToBottom(proxy: proxy, animated: false)
                }
            }
            .onChange(of: session.sortedMessages.count) { _, _ in
                if targetMessageId == nil && isPinnedToBottom && !isUserScrolling {
                    DispatchQueue.main.async {
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                }
            }
            .onChange(of: session.id) { _, _ in
                visibleMessageLimit = 80
                isPinnedToBottom = (targetMessageId == nil)
                isUserScrolling = false
                if targetMessageId == nil {
                    DispatchQueue.main.async {
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                if targetMessageId == nil && isPinnedToBottom && !isUserScrolling {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        if targetMessageId == nil && isPinnedToBottom && !isUserScrolling {
                            scrollToBottom(proxy: proxy, animated: false)
                        }
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                if targetMessageId == nil && isPinnedToBottom && !isUserScrolling {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        if targetMessageId == nil && isPinnedToBottom && !isUserScrolling {
                            scrollToBottom(proxy: proxy, animated: false)
                        }
                    }
                }
            }
            .onAppear {
                handleOnAppear(proxy: proxy)
            }
            .onChange(of: targetMessageId) { _, newTargetId in
                handleTargetMessageChange(newTargetId, proxy: proxy)
            }
    }
    
    private func handleOnAppear(proxy: ScrollViewProxy) {
        if let targetId = targetMessageId {
            isPinnedToBottom = false
            flashingMessageId = targetId
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo(targetId, anchor: .center)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                withAnimation(.easeOut(duration: 0.5)) {
                    flashingMessageId = nil
                }
            }
        } else {
            isPinnedToBottom = true
            scrollToBottom(proxy: proxy, animated: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                if targetMessageId == nil && isPinnedToBottom && !isUserScrolling {
                    scrollToBottom(proxy: proxy, animated: false)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                if targetMessageId == nil && isPinnedToBottom && !isUserScrolling {
                    scrollToBottom(proxy: proxy, animated: false)
                }
            }
        }
    }
    
    private func handleTargetMessageChange(_ newTargetId: UUID?, proxy: ScrollViewProxy) {
        if let newTargetId = newTargetId {
            isPinnedToBottom = false
            flashingMessageId = newTargetId
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo(newTargetId, anchor: .center)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                withAnimation(.easeOut(duration: 0.5)) {
                    flashingMessageId = nil
                }
            }
        } else {
            isPinnedToBottom = true
            scrollToBottom(proxy: proxy, animated: false)
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool = false) {
        guard !session.sortedMessages.isEmpty || viewModel.isGenerating else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.25)) {
                proxy.scrollTo("chatBottomAnchor", anchor: .bottom)
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo("chatBottomAnchor", anchor: .bottom)
            }
        }
    }

    private func loadModel(_ id: String) async {
        isModelActionLoading = true
        do {
            let client = HomeAIClient()
            try await client.loadModel(modelId: id)
            await connection.testConnectionAndFetchModels()
        } catch {
            viewModel.errorMessage = "Failed to load model: \(error.localizedDescription)"
            viewModel.showErrorAlert = true
        }
        isModelActionLoading = false
    }
    
    private func unloadModel(_ id: String) async {
        isModelActionLoading = true
        do {
            let client = HomeAIClient()
            try await client.unloadModel(modelId: id)
            await connection.testConnectionAndFetchModels()
        } catch {
            viewModel.errorMessage = "Failed to unload model: \(error.localizedDescription)"
            viewModel.showErrorAlert = true
        }
        isModelActionLoading = false
    }
    
    private func deleteModel(_ id: String) async {
        isModelActionLoading = true
        do {
            let client = HomeAIClient()
            try await client.deleteModel(modelId: id)
            await connection.testConnectionAndFetchModels()
            if session.selectedModel == id {
                session.selectedModel = nil
                do {
                    try modelContext.save()
                } catch {
                    AppLogger.storage.error("Failed to save modelContext after model deletion: \(error.localizedDescription, privacy: .private)")
                }
            }
        } catch {
            viewModel.errorMessage = "Failed to delete model: \(error.localizedDescription)"
            viewModel.showErrorAlert = true
        }
        isModelActionLoading = false
    }
}

private struct ChatScrollState: Equatable {
    let isNearBottom: Bool
    let isOvershotPastBottom: Bool
}

private struct NativeChatScrollModifier: ViewModifier {
    @Binding var isPinnedToBottom: Bool
    @Binding var isUserScrolling: Bool
    let hasTargetMessage: Bool
    let streamingResponseText: String
    let onScrollToBottom: () -> Void
    
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .defaultScrollAnchor(hasTargetMessage ? nil : .bottom, for: .initialOffset)
                .defaultScrollAnchor(isPinnedToBottom ? .bottom : .top, for: .sizeChanges)
                .onScrollPhaseChange { _, newPhase in
                    let userActive = (newPhase == .interacting || newPhase == .tracking || newPhase == .decelerating)
                    if isUserScrolling != userActive {
                        isUserScrolling = userActive
                    }
                }
                .onScrollGeometryChange(for: ChatScrollState.self) { geo in
                    let maxOffsetY = max(
                        -geo.contentInsets.top,
                        geo.contentSize.height + geo.contentInsets.bottom - geo.containerSize.height
                    )
                    let distanceToBottom = maxOffsetY - geo.contentOffset.y
                    let isNearBottom = distanceToBottom <= 55
                    let isOvershotPastBottom = geo.contentSize.height > 0 && geo.contentOffset.y > maxOffsetY + 8
                    return ChatScrollState(isNearBottom: isNearBottom, isOvershotPastBottom: isOvershotPastBottom)
                } action: { _, newState in
                    if newState.isOvershotPastBottom && !isUserScrolling {
                        onScrollToBottom()
                    }
                    if newState.isNearBottom {
                        if !isPinnedToBottom {
                            isPinnedToBottom = true
                        }
                    } else {
                        if isUserScrolling {
                            if isPinnedToBottom {
                                isPinnedToBottom = false
                            }
                        } else if isPinnedToBottom && !hasTargetMessage {
                            onScrollToBottom()
                        }
                    }
                }
        } else {
            content
                .defaultScrollAnchor(hasTargetMessage ? nil : .bottom)
                .onChange(of: streamingResponseText) { _, _ in
                    if !hasTargetMessage && isPinnedToBottom && !isUserScrolling {
                        onScrollToBottom()
                    }
                }
        }
    }
}

private struct HistoricalMessageBubbleRow: View, Equatable {
    let message: ChatMessage
    let modelName: String
    let isHighlighted: Bool
    let contentSnapshot: String
    let statusSnapshot: String
    let tokenCountSnapshot: Int?
    let groundingSnapshot: String?
    let attachmentCountSnapshot: Int
    let hasLegacyImageSnapshot: Bool
    let onTapAttachment: (MessageAttachment) -> Void
    let onRetry: () -> Void
    
    init(
        message: ChatMessage,
        modelName: String,
        isHighlighted: Bool,
        onTapAttachment: @escaping (MessageAttachment) -> Void,
        onRetry: @escaping () -> Void
    ) {
        self.message = message
        self.modelName = modelName
        self.isHighlighted = isHighlighted
        self.contentSnapshot = message.content
        self.statusSnapshot = message.status
        self.tokenCountSnapshot = message.tokenCount
        self.groundingSnapshot = message.groundingMetadataJson
        self.attachmentCountSnapshot = message.attachments.count
        self.hasLegacyImageSnapshot = (message.imageData != nil)
        self.onTapAttachment = onTapAttachment
        self.onRetry = onRetry
    }
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message.id == rhs.message.id &&
        lhs.message.roleRaw == rhs.message.roleRaw &&
        lhs.contentSnapshot == rhs.contentSnapshot &&
        lhs.statusSnapshot == rhs.statusSnapshot &&
        lhs.tokenCountSnapshot == rhs.tokenCountSnapshot &&
        lhs.groundingSnapshot == rhs.groundingSnapshot &&
        lhs.attachmentCountSnapshot == rhs.attachmentCountSnapshot &&
        lhs.hasLegacyImageSnapshot == rhs.hasLegacyImageSnapshot &&
        lhs.modelName == rhs.modelName &&
        lhs.isHighlighted == rhs.isHighlighted
    }
    
    var body: some View {
        MessageBubbleView(
            message: message,
            modelName: modelName,
            isSearchingWeb: false,
            webSearchStatus: nil,
            isHighlighted: isHighlighted,
            onTapAttachment: onTapAttachment,
            onRetry: onRetry
        )
    }
}

private struct StreamingAssistantBubbleView: View, Equatable {
    let content: String
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                MarkdownContentView(content: content, isUser: false, isStreaming: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .liquidGlassMessageBubble(isUser: false)
            }
            Spacer(minLength: 24)
        }
    }
}

// MARK: - Unfolded Side-Screen Context & Session Inspector Pane

public struct ChatInspectorView: View {
    @Bindable public var session: ChatSession
    @ObservedObject private var connection = ConnectionManager.shared
    public var streamingText: String = ""
    public var onSwitchModel: () -> Void
    public var onSwitchPrompt: () -> Void
    public var onRename: () -> Void
    public var onNewChat: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onClose: (() -> Void)?
    
    public init(
        session: ChatSession,
        streamingText: String = "",
        onSwitchModel: @escaping () -> Void,
        onSwitchPrompt: @escaping () -> Void,
        onRename: @escaping () -> Void,
        onNewChat: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.session = session
        self.streamingText = streamingText
        self.onSwitchModel = onSwitchModel
        self.onSwitchPrompt = onSwitchPrompt
        self.onRename = onRename
        self.onNewChat = onNewChat
        self.onOpenSettings = onOpenSettings
        self.onClose = onClose
    }
    
    private func cleanModelName(_ modelId: String) -> String {
        if modelId.isEmpty { return "Default Host Model" }
        return modelId.components(separatedBy: "/").last ?? modelId
    }
    
    private var totalTokens: Int {
        let persisted = session.sortedMessages
            .filter { !$0.isFailed }
            .reduce(0) { $0 + $1.effectiveTokenCount }
        return persisted + HomeAIClient.estimateTokenCount(streamingText)
    }
    
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Session Inspector", systemImage: "sidebar.trailing")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Color.themeText)
                    Spacer()
                    if let onClose = onClose {
                        Button(action: onClose) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundColor(Color.themeSecondaryText)
                                .frame(minWidth: 32, minHeight: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Hide Session Inspector")
                        .accessibilityIdentifier("HideSessionInspectorButton")
                    }
                }
                .padding(.top, 8)
                
                // 1. Session Overview & Metrics Grid (2-column adaptive grid)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    metricTile(
                        title: "Messages",
                        value: "\(session.sortedMessages.count)",
                        icon: "bubble.left.and.bubble.right.fill",
                        tint: .blue
                    )
                    metricTile(
                        title: "Tokens",
                        value: "\(totalTokens)",
                        icon: "number.circle.fill",
                        tint: .purple
                    )
                }
                
                // 2. Active AI Model Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "cpu")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.blue)
                        Text("Active Model")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color.themeText)
                        Spacer()
                        Circle()
                            .fill(connection.isConnected ? Color.green : Color.red)
                            .frame(width: 7, height: 7)
                    }
                    
                    Text(cleanModelName(session.selectedModel ?? connection.defaultModelID))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color.themeText)
                        .lineLimit(2)
                    
                    Text("\(connection.availableModels.filter(\.isLoaded).count) loaded • \(connection.availableModels.count) total")
                        .font(.system(size: 11))
                        .foregroundColor(Color.themeSecondaryText)
                    
                    Button {
                        onSwitchModel()
                    } label: {
                        HStack {
                            Text("Switch Model")
                                .font(.system(size: 11.5, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundColor(.blue)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background(Capsule().fill(Color.blue.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .liquidGlass(cornerRadius: 14, strokeOpacity: 0.6)
                
                // 3. System Prompt Role Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "text.bubble.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.cyan)
                        Text("System Role")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color.themeText)
                        Spacer()
                    }
                    
                    Text(session.effectivePromptTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color.themeText)
                        .lineLimit(1)
                    
                    Text(session.systemPrompt.isEmpty ? connection.activeSystemPrompt.promptText : session.systemPrompt)
                        .font(.system(size: 11))
                        .foregroundColor(Color.themeSecondaryText)
                        .lineLimit(3)
                    
                    Button {
                        onSwitchPrompt()
                    } label: {
                        HStack {
                            Text("Change Prompt")
                                .font(.system(size: 11.5, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundColor(.cyan)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 10)
                        .background(Capsule().fill(Color.cyan.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .liquidGlass(cornerRadius: 14, strokeOpacity: 0.6)
                
                // 4. Quick Actions Grid
                VStack(alignment: .leading, spacing: 8) {
                    Text("Quick Actions")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(Color.themeSecondaryText)
                    
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        quickActionTile(title: "Rename", icon: "pencil", tint: .orange) {
                            onRename()
                        }
                        
                        if let onNewChat = onNewChat {
                            quickActionTile(title: "New Chat", icon: "plus.bubble", tint: .blue) {
                                onNewChat()
                            }
                        }
                        
                        quickActionTile(title: "Refresh", icon: "arrow.clockwise", tint: .green) {
                            Task { await connection.testConnectionAndFetchModels() }
                        }
                        
                        if let onOpenSettings = onOpenSettings {
                            quickActionTile(title: "Settings", icon: "gearshape.fill", tint: .secondary) {
                                onOpenSettings()
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
        .background(Color.themeBackground.opacity(0.96))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ChatInspectorPane")
    }
    
    @ViewBuilder
    private func metricTile(title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(tint)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.themeSecondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(Color.themeText)
                .lineLimit(1)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(cornerRadius: 12, strokeOpacity: 0.5)
    }
    
    @ViewBuilder
    private func quickActionTile(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(tint)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.themeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .liquidGlass(cornerRadius: 10, strokeOpacity: 0.5, isInteractive: true)
        }
        .buttonStyle(.plain)
    }
}

struct ModelSwitcherSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var connection = ConnectionManager.shared
    var session: ChatSession
    var loadingModelId: String? = nil
    var onAction: (String, Bool) async -> Void
    @State private var editingModelSettings: HomeAIModel? = nil
    
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Switch Model for this Chat")
                    .font(.title3)
                    .fontWeight(.bold)
                    .foregroundColor(.themeText)
                    .padding(.horizontal)
                    .padding(.top)
                
                let loadedModels = connection.availableModels.filter { $0.isLoaded }
                let unloadedModels = connection.availableModels.filter { !$0.isLoaded }
                let gridColumns = [GridItem(.adaptive(minimum: horizontalSizeClass == .regular ? 280 : 320), spacing: 12)]
                
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Section 1: Loaded Models (Active)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Loaded Models (Active)")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundColor(.blue)
                                .padding(.horizontal)
                            
                            if loadedModels.isEmpty {
                                Text("No active models loaded.")
                                    .font(.caption)
                                    .foregroundColor(.themeSecondaryText)
                                    .padding(.horizontal)
                            } else {
                                LazyVGrid(columns: gridColumns, spacing: 10) {
                                    ForEach(loadedModels) { model in
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(model.effectiveDisplayName)
                                                    .font(.headline)
                                                    .foregroundColor(.themeText)
                                                    .lineLimit(1)
                                                if let alias = model.settings?.modelAlias, alias != model.id {
                                                    Text(model.id)
                                                        .font(.caption2)
                                                        .foregroundColor(.themeSecondaryText)
                                                        .lineLimit(1)
                                                }
                                            }
                                            Spacer()
                                            Button {
                                                editingModelSettings = model
                                            } label: {
                                                Image(systemName: "slider.horizontal.3")
                                                    .foregroundColor(.blue)
                                                    .font(.system(size: 14))
                                                    .frame(minWidth: 44, minHeight: 44)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.borderless)
                                            .accessibilityLabel("Configure \(model.effectiveDisplayName)")
                                            
                                            if loadingModelId == model.id {
                                                ProgressView()
                                                    .controlSize(.small)
                                                    .frame(width: 44, height: 44)
                                            } else {
                                                Button {
                                                    Task {
                                                        await onAction(model.id, false)
                                                    }
                                                } label: {
                                                    Image(systemName: "eject.fill")
                                                        .foregroundColor(.orange)
                                                        .font(.system(size: 14))
                                                        .frame(minWidth: 44, minHeight: 44)
                                                        .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.borderless)
                                                .disabled(loadingModelId != nil)
                                                .accessibilityLabel("Unload \(model.effectiveDisplayName)")
                                            }
                                        }
                                        .padding()
                                        .background(
                                            RoundedRectangle(cornerRadius: 12)
                                                .fill(session.selectedModel == model.id ? Color.blue.opacity(0.15) : Color.themeSurface)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 12)
                                                        .stroke(session.selectedModel == model.id ? Color.blue : Color.clear, lineWidth: 1.5)
                                                )
                                        )
                                        .onTapGesture {
                                            if loadingModelId == nil {
                                                session.selectedModel = model.id
                                                do {
                                                    try session.modelContext?.save()
                                                } catch {
                                                    AppLogger.storage.error("Failed to save session model selection: \(error.localizedDescription, privacy: .private)")
                                                }
                                                dismiss()
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                        
                        // Section 2: Unloaded Models (Available)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Unloaded Models (Available)")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundColor(.themeSecondaryText)
                                .padding(.horizontal)
                            
                            if unloadedModels.isEmpty {
                                Text("All available models are loaded.")
                                    .font(.caption)
                                    .foregroundColor(.themeSecondaryText)
                                    .padding(.horizontal)
                            } else {
                                LazyVGrid(columns: gridColumns, spacing: 10) {
                                    ForEach(unloadedModels) { model in
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(model.effectiveDisplayName)
                                                    .font(.headline)
                                                    .foregroundColor(.themeSecondaryText)
                                                    .lineLimit(1)
                                                if let alias = model.settings?.modelAlias, alias != model.id {
                                                    Text(model.id)
                                                        .font(.caption2)
                                                        .foregroundColor(.themeSecondaryText)
                                                        .lineLimit(1)
                                                }
                                            }
                                            Spacer()
                                            Button {
                                                editingModelSettings = model
                                            } label: {
                                                Image(systemName: "slider.horizontal.3")
                                                    .foregroundColor(.blue)
                                                    .font(.system(size: 14))
                                                    .frame(minWidth: 44, minHeight: 44)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.borderless)
                                            .accessibilityLabel("Configure \(model.effectiveDisplayName)")
                                            
                                            if loadingModelId == model.id {
                                                ProgressView()
                                                    .controlSize(.small)
                                                    .frame(width: 44, height: 44)
                                            } else {
                                                Button {
                                                    Task {
                                                        await onAction(model.id, true)
                                                    }
                                                } label: {
                                                    Image(systemName: "play.fill")
                                                        .foregroundColor(.blue)
                                                        .font(.system(size: 14))
                                                        .frame(minWidth: 44, minHeight: 44)
                                                        .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.borderless)
                                                .disabled(loadingModelId != nil)
                                                .accessibilityLabel("Load \(model.effectiveDisplayName)")
                                            }
                                        }
                                        .padding()
                                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.themeSurface.opacity(0.5)))
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }
                }
                .sheet(item: $editingModelSettings) { model in
                    ModelSettingsView(model: model)
                }
                
                HStack {
                    Spacer()
                    Button("Cancel") {
                        dismiss()
                    }
                    .font(.headline)
                    .foregroundColor(.blue)
                    .padding()
                }
            }
            .background(Color.themeBackground.ignoresSafeArea())
        }
    }
}
