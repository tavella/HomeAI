import SwiftUI
import SwiftData

public struct ConversationListView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<Conversation> { !$0.isTrashed }, sort: \Conversation.updatedAt, order: .reverse) private var sessions: [Conversation]
    @Query(filter: #Predicate<Conversation> { $0.isTrashed }) private var trashedSessions: [Conversation]
    
    @Binding public var selectedSession: Conversation?
    @Binding public var targetMessageId: UUID?
    @Binding public var showingSettings: Bool
    
    @StateObject private var searchViewModel = ConversationSearchViewModel()
    @FocusState private var isSearchFocused: Bool
    
    @State private var sessionToRename: Conversation? = nil
    @State private var renameText = ""
    @State private var showingRenameAlert = false
    @State private var showingDeletedChats = false
    
    @ObservedObject private var connection = ConnectionManager.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    public var isLandscape: Bool = false
    
    public init(
        selectedSession: Binding<ChatSession?>,
        targetMessageId: Binding<UUID?> = .constant(nil),
        showingSettings: Binding<Bool> = .constant(false),
        isLandscape: Bool = false
    ) {
        self._selectedSession = selectedSession
        self._targetMessageId = targetMessageId
        self._showingSettings = showingSettings
        self.isLandscape = isLandscape
    }
    
    private var isDuoLandscape: Bool {
        DuoDeviceHelper.isDuoDevice && isLandscape
    }
    
    private var isSearchingActive: Bool {
        !searchViewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            // Header Bar: App Name, Status Pill, and Action Buttons
            HStack(alignment: .center, spacing: 6) {
                Text("HomeAI")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Color.themeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(2)
                
                StatusBadgeView(
                    isConnected: connection.isConnected,
                    isTesting: connection.isTestingConnection,
                    compact: true
                )
                .layoutPriority(1)
                
                Spacer(minLength: 4)
                
                HStack(spacing: 6) {
                    Button {
                        showingDeletedChats = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "trash")
                                .font(.system(size: 13.5, weight: .semibold))
                            if !trashedSessions.isEmpty {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 3, y: -3)
                            }
                        }
                    }
                    .glassButtonStyle()
                    .accessibilityLabel("Deleted Chats")
                    
                    if !isDuoLandscape {
                        Button {
                            showingSettings = true
                        } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .glassButtonStyle()
                        .accessibilityLabel("Settings")
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 8)
            
            // Sticky Search Bar pinned above list with Liquid Glass styling
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(isSearchFocused ? .blue : Color.themeSecondaryText)
                    .font(.system(size: 15))
                
                TextField("Search conversations and messages...", text: $searchViewModel.searchText)
                    .font(.system(size: 14))
                    .foregroundColor(Color.themeText)
                    .focused($isSearchFocused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                
                if !searchViewModel.searchText.isEmpty || isSearchFocused {
                    Button {
                        searchViewModel.clearSearch()
                        isSearchFocused = false
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    } label: {
                        if !searchViewModel.searchText.isEmpty {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(Color.themeSecondaryText)
                                .font(.system(size: 16))
                        } else {
                            Text("Cancel")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.blue)
                        }
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .liquidGlass(cornerRadius: 16, strokeOpacity: isSearchFocused ? 0.9 : 0.4, isInteractive: true)
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            
            // Content Area: Search Results or Conversations List
            if isSearchingActive {
                searchResultsView
            } else {
                conversationsListView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scrollDismissesKeyboard(.immediately)
        .background(Color.themeBackground.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .task {
            searchViewModel.setupSearchPipeline {
                sessions
            }
        }
        .onChange(of: sessions) { _, newSessions in
            if isSearchingActive {
                searchViewModel.performSearch(query: searchViewModel.searchText, sessions: newSessions)
            }
        }
        .alert("Rename Conversation", isPresented: $showingRenameAlert) {
            TextField("Conversation Title", text: $renameText)
            Button("Save") {
                if let session = sessionToRename {
                    let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    session.title = trimmed.isEmpty ? "New Conversation" : trimmed
                    session.updatedAt = Date()
                    try? modelContext.save()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a new title for this conversation.")
        }
        .sheet(isPresented: $showingDeletedChats) {
            DeletedChatsView()
        }
    }
    
    // MARK: - Search Results View
    private var searchResultsView: some View {
        Group {
            if searchViewModel.isSearching && searchViewModel.results.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                        .tint(.blue)
                    Text("Searching conversations...")
                        .font(.footnote)
                        .foregroundColor(Color.themeSecondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if searchViewModel.results.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 40))
                        .foregroundColor(Color.themeSecondaryText.opacity(0.6))
                    Text("No conversations found")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Color.themeText)
                    Text("No messages or conversations match '\(searchViewModel.searchText)'")
                        .font(.caption)
                        .foregroundColor(Color.themeSecondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    Section {
                        ForEach(searchViewModel.results) { result in
                            Button {
                                isSearchFocused = false
                                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                targetMessageId = result.matchedMessage?.id
                                selectedSession = result.session
                            } label: {
                                ConversationSearchResultRowView(result: result)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.themeSurface)
                        }
                    } header: {
                        HStack {
                            Text("Search Results (\(searchViewModel.results.count))")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(Color.themeSecondaryText)
                            Spacer()
                        }
                        .textCase(nil)
                        .padding(.bottom, 4)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollDismissesKeyboard(.immediately)
                .scrollContentBackground(.hidden)
                .background(Color.themeBackground)
            }
        }
    }
    
    // MARK: - Conversations List View
    private var conversationsListView: some View {
        List(selection: $selectedSession) {
            Section {
                ForEach(sessions) { session in
                    NavigationLink(value: session) {
                        ConversationRowView(session: session) {
                            sessionToRename = session
                            renameText = session.title
                            showingRenameAlert = true
                        }
                    }
                    .listRowBackground(Color.themeSurface)
                    .contextMenu {
                        Button {
                            sessionToRename = session
                            renameText = session.title
                            showingRenameAlert = true
                        } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        
                        Button(role: .destructive) {
                            deleteSession(session)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            deleteSession(session)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        
                        Button {
                            sessionToRename = session
                            renameText = session.title
                            showingRenameAlert = true
                        } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        .tint(.orange)
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Text("Conversations")
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundColor(connection.appTheme == "warm_navy" ? Color.themeSecondaryText : nil)
                    Spacer(minLength: 4)
                    if !isDuoLandscape {
                        Button {
                            createNewSession()
                        } label: {
                            Label("New Chat", systemImage: "plus")
                                .font(.system(size: 11.5, weight: .bold))
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .glassProminentButtonStyle()
                    }
                }
                .textCase(nil)
                .padding(.bottom, 4)
            }
            
            Section {
                Button {
                    showingDeletedChats = true
                } label: {
                    HStack {
                        Label("Deleted Chats", systemImage: "trash")
                            .foregroundColor(Color.themeSecondaryText)
                            .font(.system(size: 14, weight: .medium))
                        Spacer()
                        if !trashedSessions.isEmpty {
                            Text("\(trashedSessions.count)")
                                .font(.caption2)
                                .fontWeight(.bold)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.2)))
                                .foregroundColor(.orange)
                        }
                    }
                }
                .listRowBackground(Color.themeSurface)
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.horizontal, 12, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .scrollContentBackground(.hidden)
        .background(Color.themeBackground)
    }
    
    private func createNewSession() {
        let activePrompt = connection.activeSystemPrompt
        let newSession = Conversation(
            title: "New Conversation",
            systemPrompt: activePrompt.promptText,
            selectedModel: connection.defaultModelID.isEmpty ? nil : connection.defaultModelID,
            systemPromptTitle: activePrompt.name
        )
        modelContext.insert(newSession)
        try? modelContext.save()
        targetMessageId = nil
        selectedSession = newSession
    }
    
    private func deleteSession(_ session: Conversation) {
        let wasSelected = (selectedSession?.id == session.id)
        session.isTrashed = true
        session.trashedAt = Date()
        session.screenshotPath = nil
        connection.deleteCachedPreview(for: session.id)
        try? modelContext.save()
        if wasSelected {
            targetMessageId = nil
            if horizontalSizeClass == .regular {
                selectedSession = sessions.first(where: { $0.id != session.id && !$0.isTrashed })
            } else {
                selectedSession = nil
            }
        }
    }
}
