import SwiftUI
import SwiftData

public struct PrivacyShieldView: View {
    public var body: some View {
        ZStack {
            Color.themeBackground
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 64))
                    .foregroundColor(.blue)
                Text("HomeAI Protected")
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundColor(Color.themeText)
                Text("App content is hidden for privacy and security.")
                    .font(.caption)
                    .foregroundColor(Color.themeSecondaryText)
            }
        }
    }
}

private struct WindowSizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

/// Adapts navigation bar visibility so standard iPhones/iPads use the custom floating header island
/// while iPhone Duo (iOS 27.1+ `toolbarVerticalEdge != nil`) populates the native side-screen vertical bar.
public struct AdaptiveVerticalBarModifier: ViewModifier {
    public var onToggleSidebar: (() -> Void)?
    public var onNewChat: (() -> Void)?
    public var onSwitchModel: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onToggleInspector: (() -> Void)?
    public var isInspectorVisible: Bool
    public var isSidebarCollapsed: Bool
    public var isRegularWidth: Bool

    public init(
        onToggleSidebar: (() -> Void)? = nil,
        onNewChat: (() -> Void)? = nil,
        onSwitchModel: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onToggleInspector: (() -> Void)? = nil,
        isInspectorVisible: Bool = false,
        isSidebarCollapsed: Bool = false,
        isRegularWidth: Bool = false
    ) {
        self.onToggleSidebar = onToggleSidebar
        self.onNewChat = onNewChat
        self.onSwitchModel = onSwitchModel
        self.onOpenSettings = onOpenSettings
        self.onToggleInspector = onToggleInspector
        self.isInspectorVisible = isInspectorVisible
        self.isSidebarCollapsed = isSidebarCollapsed
        self.isRegularWidth = isRegularWidth
    }

    public func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.modifier(
                DuoVerticalBarInnerModifier(
                    onToggleSidebar: onToggleSidebar,
                    onNewChat: onNewChat,
                    onSwitchModel: onSwitchModel,
                    onOpenSettings: onOpenSettings,
                    onToggleInspector: onToggleInspector,
                    isInspectorVisible: isInspectorVisible,
                    isSidebarCollapsed: isSidebarCollapsed,
                    isRegularWidth: isRegularWidth
                )
            )
        } else {
            content
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
        }
    }
}

@available(iOS 27.1, *)
private struct DuoVerticalBarInnerModifier: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge

    var onToggleSidebar: (() -> Void)?
    var onNewChat: (() -> Void)?
    var onSwitchModel: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onToggleInspector: (() -> Void)?
    var isInspectorVisible: Bool
    var isSidebarCollapsed: Bool
    var isRegularWidth: Bool

    func body(content: Content) -> some View {
        if toolbarVerticalEdge != nil {
            content
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarVerticalBehavior(.automatic)
                .toolbarVerticalCompressionBehavior(.prefersToolbarItems)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if let onNewChat = onNewChat {
                            Button {
                                onNewChat()
                            } label: {
                                Label("New Chat", systemImage: "square.and.pencil")
                            }
                            .accessibilityIdentifier("VerticalBarNewChatButton")
                        }

                        if let onToggleSidebar = onToggleSidebar {
                            Button {
                                onToggleSidebar()
                            } label: {
                                Label(
                                    isSidebarCollapsed ? "Show Sidebar" : "Hide Sidebar",
                                    systemImage: isSidebarCollapsed ? "sidebar.left" : "sidebar.leading"
                                )
                            }
                            .accessibilityIdentifier("VerticalBarSidebarButton")
                        }

                        if let onSwitchModel = onSwitchModel {
                            Button {
                                onSwitchModel()
                            } label: {
                                Label("Switch Model", systemImage: "cpu")
                            }
                            .accessibilityIdentifier("VerticalBarModelButton")
                        }

                        if isRegularWidth, let onToggleInspector = onToggleInspector {
                            Button {
                                onToggleInspector()
                            } label: {
                                Label(
                                    isInspectorVisible ? "Hide Inspector" : "Show Inspector",
                                    systemImage: "sidebar.trailing"
                                )
                            }
                            .accessibilityIdentifier("VerticalBarInspectorButton")
                        }
                    }
                    .axisBehavior(.verticalPreferred)

                    if let onOpenSettings = onOpenSettings {
                        ToolbarItem(placement: .bottomBar) {
                            Button {
                                onOpenSettings()
                            } label: {
                                Label("Settings", systemImage: "gearshape")
                            }
                            .accessibilityIdentifier("VerticalBarSettingsButton")
                        }
                        .axisBehavior(.verticalPreferred)
                    }
                }
        } else {
            content
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
                .toolbar(removing: .sidebarToggle)
        }
    }
}

public struct MainView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Query(filter: #Predicate<Conversation> { !$0.isTrashed }, sort: \Conversation.updatedAt, order: .reverse) private var sessions: [Conversation]
    
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selectedSession: Conversation? = nil
    @State private var targetMessageId: UUID? = nil
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .sidebar
    @State private var showingSettings: Bool = false
    @State private var showingInspector: Bool = true
    @State private var isLandscape: Bool = false
    @State private var windowSize: CGSize = .zero
    @ObservedObject private var connection = ConnectionManager.shared
    
    public init() {}
    
    public var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $preferredCompactColumn) {
            ConversationListView(
                selectedSession: $selectedSession,
                targetMessageId: $targetMessageId,
                showingSettings: $showingSettings,
                isLandscape: isLandscape
            )
            .navigationSplitViewColumnWidth(
                min: 245,
                ideal: isLandscape ? 260 : 250,
                max: 295
            )
        } detail: {
            Group {
                if let session = selectedSession, !session.isTrashed {
                    ChatDetailView(
                        session: session,
                        targetMessageId: targetMessageId,
                        onBack: {
                            if horizontalSizeClass == .compact {
                                selectedSession = nil
                                preferredCompactColumn = .sidebar
                            } else {
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    columnVisibility = .all
                                }
                            }
                        },
                        onToggleSidebar: {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                if columnVisibility == .detailOnly {
                                    columnVisibility = .all
                                } else {
                                    columnVisibility = .detailOnly
                                }
                            }
                        },
                        onNewChat: {
                            createAndSelectNewSession()
                        },
                        onOpenSettings: {
                            showingSettings = true
                        },
                        isSidebarCollapsed: columnVisibility == .detailOnly,
                        isLandscape: isLandscape,
                        showingInspector: $showingInspector
                    )
                } else {
                    fallbackDetailWorkspace
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.themeBackground.ignoresSafeArea())
        }
        .navigationSplitViewStyle(.balanced)
        .background(Color.themeBackground.ignoresSafeArea())
        .background(
            GeometryReader { proxy in
                Color.clear
                    .preference(key: WindowSizePreferenceKey.self, value: proxy.size)
            }
        )
        .onPreferenceChange(WindowSizePreferenceKey.self) { size in
            guard size.width > 0, size.height > 0 else { return }
            windowSize = size
            let landscape = size.width > size.height
            if isLandscape != landscape {
                isLandscape = landscape
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            updateOrientationFromWindowScene()
            ensureValidSplitState()
        }
        .onChange(of: horizontalSizeClass) { _, newSizeClass in
            if newSizeClass == .regular {
                columnVisibility = .all
            }
            ensureValidSplitState()
        }
        .onChange(of: verticalSizeClass) { _, _ in
            updateOrientationFromWindowScene()
            ensureValidSplitState()
        }
        .onChange(of: sessions.count) { _, _ in
            ensureValidSplitState()
        }
        .onChange(of: selectedSession) { _, newSession in
            if let newSession = newSession, !newSession.isTrashed {
                preferredCompactColumn = .detail
                if let target = targetMessageId, !newSession.sortedMessages.contains(where: { $0.id == target }) {
                    targetMessageId = nil
                }
            } else {
                preferredCompactColumn = .sidebar
                columnVisibility = .all
                targetMessageId = nil
            }
        }
        .modifier(HingeStateObserverModifier {
            columnVisibility = .all
            updateOrientationFromWindowScene()
            ensureValidSplitState()
        })
        .onAppear {
            updateOrientationFromWindowScene()
            connection.updateWindowUserInterfaceStyle()
            ensureValidSplitState()
        }
        .task {
            HomeAIApp.purgeExpiredTrashedChats(modelContext: modelContext)
            connection.updateWindowUserInterfaceStyle()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-openSettings") {
                showingSettings = true
            }
            if ProcessInfo.processInfo.arguments.contains("-openChat"), let first = sessions.first {
                selectedSession = first
                preferredCompactColumn = .detail
            }
            if ProcessInfo.processInfo.arguments.contains("-createNewChat") {
                let defaultModel = connection.defaultModelID
                let activePrompt = connection.activeSystemPrompt
                let newSession = ChatSession(
                    title: "Project Strategy Discussion",
                    systemPrompt: activePrompt.promptText,
                    selectedModel: defaultModel.isEmpty ? "mlx-community/Qwen2.5-7B-Instruct-4bit" : defaultModel,
                    systemPromptTitle: activePrompt.name
                )
                let sampleMsg = ChatMessage(role: .assistant, content: "Hello! How can I assist with your project today?")
                newSession.messages = [sampleMsg]
                modelContext.insert(newSession)
                try? modelContext.save()
                selectedSession = newSession
                preferredCompactColumn = .detail
            }
            #endif
            ensureValidSplitState()
            await connection.ensureApiKeyLoaded()
            if connection.hasPreviousConnection {
                await connection.testConnectionAndFetchModels(isLaunchCheck: true)
            } else {
                showingSettings = true
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                connection.updateWindowUserInterfaceStyle()
                updateOrientationFromWindowScene()
                ensureValidSplitState()
                if connection.hasPreviousConnection && connection.activeGeneratingSessionID == nil {
                    Task {
                        await connection.testConnectionAndFetchModels(isLaunchCheck: true)
                    }
                }
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(isInitialSetup: !connection.hasPreviousConnection)
        }
        .overlay {
            // Only show privacy shield when fully backgrounded so fold/unfold hinge transitions never flash black
            if scenePhase == .background {
                PrivacyShieldView()
            }
        }
    }
    
    // MARK: - Fallback Multi-Column Detail Workspace
    
    @ViewBuilder
    private var fallbackDetailWorkspace: some View {
        VStack(spacing: 0) {
            // Top bar so sidebar toggle, status, and quick actions are always reachable
            HStack(spacing: 12) {
                if horizontalSizeClass == .regular && !(DuoDeviceHelper.isDuoDevice && isLandscape) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
                        }
                    } label: {
                        Image(systemName: columnVisibility == .detailOnly ? "sidebar.left" : "sidebar.leading")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Color.themeText)
                    }
                    .glassButtonStyle()
                    .accessibilityLabel(columnVisibility == .detailOnly ? "Expand sidebar" : "Collapse sidebar")
                    .accessibilityIdentifier("FallbackToggleSidebarButton")
                }
                
                Text("HomeAI Workspace")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(Color.themeText)
                
                Spacer()
                
                StatusBadgeView(
                    isConnected: connection.isConnected,
                    isTesting: connection.isTestingConnection
                )
                
                Button {
                    showingSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 14, weight: .semibold))
                }
                .glassButtonStyle()
                .accessibilityLabel("Settings")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            
            ScrollView {
                VStack(spacing: 20) {
                    if !connection.hasPreviousConnection {
                        ContentUnavailableView {
                            Label("Setup Connection", systemImage: "antenna.radiowaves.left.and.right.slash")
                        } description: {
                            Text("No server connection configured. Set up your local oMLX host address and port to start chatting.")
                        } actions: {
                            Button("Set Up Connection") {
                                showingSettings = true
                            }
                            .glassProminentButtonStyle()
                        }
                        .padding(.top, 24)
                    } else {
                        ContentUnavailableView {
                            Label("Ready to Chat", systemImage: "bubble.left.and.bubble.right.fill")
                        } description: {
                            Text("Start a new conversation or select an existing thread from the sidebar.")
                        } actions: {
                            Button("Start New Conversation") {
                                createAndSelectNewSession()
                            }
                            .glassProminentButtonStyle()
                        }
                        .padding(.top, 16)
                    }
                    
                    // Adaptive 2-column overview grid utilizing unfolded canvas
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 220), spacing: 14)],
                        spacing: 14
                    ) {
                        LiquidGlassCard(
                            icon: "server.rack",
                            title: "Inference Host",
                            subtitle: connection.hasPreviousConnection ? "\(connection.hostName):\(String(connection.port))" : "Not Configured",
                            tint: connection.isConnected ? .green : .orange
                        ) {
                            HStack {
                                Text(connection.isConnected ? "Server Online" : "Offline / Disconnected")
                                    .font(.caption)
                                    .foregroundColor(Color.themeSecondaryText)
                                Spacer()
                                Button("Configure") {
                                    showingSettings = true
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.blue)
                            }
                        }
                        
                        LiquidGlassCard(
                            icon: "cpu",
                            title: "Active Model",
                            subtitle: connection.defaultModelID.isEmpty ? "Default Host Model" : connection.defaultModelID,
                            tint: .blue
                        ) {
                            HStack {
                                Text("\(connection.availableModels.filter(\.isLoaded).count) loaded / \(connection.availableModels.count) available")
                                    .font(.caption)
                                    .foregroundColor(Color.themeSecondaryText)
                                Spacer()
                                Button("New Chat") {
                                    createAndSelectNewSession()
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.blue)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 24)
            }
        }
        .modifier(
            AdaptiveVerticalBarModifier(
                onToggleSidebar: {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
                    }
                },
                onNewChat: {
                    createAndSelectNewSession()
                },
                onOpenSettings: {
                    showingSettings = true
                },
                isSidebarCollapsed: columnVisibility == .detailOnly,
                isRegularWidth: horizontalSizeClass == .regular
            )
        )
    }
    
    // MARK: - Helpers
    
    private func createAndSelectNewSession() {
        let defaultModel = connection.defaultModelID
        let activePrompt = connection.activeSystemPrompt
        let newSession = ChatSession(
            title: "New Conversation",
            systemPrompt: activePrompt.promptText,
            selectedModel: defaultModel.isEmpty ? nil : defaultModel,
            systemPromptTitle: activePrompt.name
        )
        modelContext.insert(newSession)
        try? modelContext.save()
        targetMessageId = nil
        selectedSession = newSession
        preferredCompactColumn = .detail
    }
    
    private func ensureValidSplitState() {
        // Clear selection if trashed
        if let current = selectedSession, current.isTrashed {
            selectedSession = nil
        }
        
        // In unfolded / regular horizontal size class, always keep a valid conversation selected
        // so the detail column never renders blank.
        if horizontalSizeClass == .regular {
            if selectedSession == nil {
                if let firstActive = sessions.first(where: { !$0.isTrashed }) {
                    selectedSession = firstActive
                } else if connection.hasPreviousConnection {
                    createAndSelectNewSession()
                } else {
                    columnVisibility = .all
                }
            }
        } else {
            // In compact folded mode, never stay stuck on an empty detail column
            if selectedSession == nil && preferredCompactColumn == .detail {
                if let firstActive = sessions.first(where: { !$0.isTrashed }) {
                    selectedSession = firstActive
                } else {
                    preferredCompactColumn = .sidebar
                }
            }
        }
    }
    
    private func updateOrientationFromWindowScene() {
        #if canImport(UIKit)
        if let windowScene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            if let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first,
               window.bounds.width > 0, window.bounds.height > 0 {
                isLandscape = window.bounds.width > window.bounds.height
                return
            }
            let bounds = windowScene.coordinateSpace.bounds
            if bounds.width > 0, bounds.height > 0 {
                isLandscape = bounds.width > bounds.height
                return
            }
            let orientation = windowScene.interfaceOrientation
            if orientation.isLandscape {
                isLandscape = true
            } else if orientation.isPortrait {
                isLandscape = false
            }
        }
        #endif
    }
}

private struct HingeStateObserverModifier: ViewModifier {
    var onPostureChanged: () -> Void
    
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { oldContext, newContext in
                if oldContext.hinge?.status != newContext.hinge?.status {
                    onPostureChanged()
                }
            }
        } else {
            content
        }
    }
}
