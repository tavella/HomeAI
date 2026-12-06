import SwiftUI
import SwiftData

public struct DeletedChatsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    
    @Query(filter: #Predicate<Conversation> { $0.isTrashed }, sort: \Conversation.trashedAt, order: .reverse)
    private var trashedConversations: [Conversation]
    
    @State private var showingDeleteAllConfirmation = false
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            Group {
                if trashedConversations.isEmpty {
                    ContentUnavailableView {
                        Label("No Deleted Chats", systemImage: "trash")
                    } description: {
                        Text("Conversations moved to trash will appear here for 30 days before being permanently deleted.")
                    }
                } else {
                    List {
                        Section {
                            ForEach(trashedConversations) { conversation in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(conversation.title)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundColor(Color.themeText)
                                        .lineLimit(1)
                                    
                                    HStack(spacing: 6) {
                                        Image(systemName: "clock")
                                            .font(.caption2)
                                            .foregroundColor(.orange)
                                        Text(daysRemainingDescription(for: conversation.trashedAt))
                                            .font(.caption)
                                            .foregroundColor(Color.themeSecondaryText)
                                    }
                                }
                                .padding(.vertical, 4)
                                .listRowBackground(Color.themeSurface)
                                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                    Button {
                                        restoreConversation(conversation)
                                    } label: {
                                        Label("Restore", systemImage: "arrow.uturn.backward")
                                    }
                                    .tint(.blue)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        deleteImmediately(conversation)
                                    } label: {
                                        Label("Delete", systemImage: "trash.fill")
                                    }
                                }
                            }
                        } header: {
                            Text("Conversations are permanently deleted after 30 days.")
                                .font(.footnote)
                                .foregroundColor(Color.themeSecondaryText)
                                .textCase(nil)
                                .padding(.bottom, 4)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .background(Color.themeBackground)
                }
            }
            .background(Color.themeBackground)
            .navigationTitle("Deleted Chats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !trashedConversations.isEmpty {
                        Button(role: .destructive) {
                            showingDeleteAllConfirmation = true
                        } label: {
                            Text("Delete All")
                                .foregroundColor(.red)
                                .fontWeight(.semibold)
                        }
                    }
                }
            }
            .confirmationDialog(
                "Delete All Trashed Chats?",
                isPresented: $showingDeleteAllConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete All Immediately", role: .destructive) {
                    deleteAllImmediately()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This action cannot be undone. All deleted conversations will be permanently removed across all your iCloud devices.")
            }
        }
    }
    
    public func daysRemainingDescription(for trashedAt: Date?) -> String {
        guard let trashed = trashedAt else { return "30 days left" }
        let calendar = Calendar.current
        guard let expiration = calendar.date(byAdding: .day, value: 30, to: trashed) else { return "30 days left" }
        let startOfToday = calendar.startOfDay(for: Date())
        let startOfExpiration = calendar.startOfDay(for: expiration)
        let components = calendar.dateComponents([.day], from: startOfToday, to: startOfExpiration)
        let days = max(0, components.day ?? 0)
        if days == 0 {
            return "Expiring today"
        } else if days == 1 {
            return "1 day left"
        } else {
            return "\(days) days left"
        }
    }
    
    private func restoreConversation(_ conversation: Conversation) {
        conversation.isTrashed = false
        conversation.trashedAt = nil
        conversation.updatedAt = Date()
        try? modelContext.save()
    }
    
    private func deleteImmediately(_ conversation: Conversation) {
        ConnectionManager.shared.deleteCachedPreview(for: conversation.id)
        modelContext.delete(conversation)
        try? modelContext.save()
    }
    
    private func deleteAllImmediately() {
        for conv in trashedConversations {
            ConnectionManager.shared.deleteCachedPreview(for: conv.id)
            modelContext.delete(conv)
        }
        try? modelContext.save()
    }
}
