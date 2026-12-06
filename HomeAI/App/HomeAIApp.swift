import SwiftUI
import SwiftData

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }
    
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable : Any]
    ) async -> UIBackgroundFetchResult {
        return .newData
    }
}

@main
struct HomeAIApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    let container: ModelContainer
    
    init() {
        var initError: String? = nil
        var isCloudKitSuccess = false
        
        do {
            let schema = Schema([
                Conversation.self,
                ChatMessage.self,
                MessageAttachment.self,
                HostPreset.self,
                MCPServerConfig.self
            ])
            let config = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .private("iCloud.es.zombielawng.nom.HomeAIApp")
            )
            container = try ModelContainer(for: schema, configurations: [config])
            isCloudKitSuccess = true
        } catch {
            initError = error.localizedDescription
            AppLogger.storage.error("Failed to initialize persistent ModelContainer with CloudKit: \(error.localizedDescription, privacy: .private). Falling back to local store.")
            do {
                let schema = Schema([
                    Conversation.self,
                    ChatMessage.self,
                    MessageAttachment.self,
                    HostPreset.self,
                    MCPServerConfig.self
                ])
                let localConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, cloudKitDatabase: .none)
                container = try ModelContainer(for: schema, configurations: [localConfig])
            } catch {
                AppLogger.storage.error("Failed to initialize local persistent ModelContainer: \(error.localizedDescription, privacy: .private). Falling back to in-memory store.")
                do {
                    let schema = Schema([
                        Conversation.self,
                        ChatMessage.self,
                        MessageAttachment.self,
                        HostPreset.self,
                        MCPServerConfig.self
                    ])
                    let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                    container = try ModelContainer(for: schema, configurations: [fallbackConfig])
                } catch {
                    fatalError("Fatal: Could not initialize fallback in-memory ModelContainer: \(error)")
                }
            }
        }
        
        let success = isCloudKitSuccess
        let errMsg = initError
        MainActor.assumeIsolated {
            CloudKitSyncMonitor.shared.setInitializationResult(isCloudKit: success, error: errMsg)
        }
    }
    
    var body: some Scene {
        WindowGroup {
            MainView()
                .background(Color.themeBackground.ignoresSafeArea())
                .task {
                    Task.detached(priority: .utility) {
                        DocumentExporter.shared.cleanupTemporaryFiles()
                    }
                    await CloudKitSyncMonitor.shared.checkAccountStatus()
                }
        }
        .modelContainer(container)
    }
    
    /// Auto-purges conversations moved to trash older than 30 days.
    @MainActor
    public static func purgeExpiredTrashedChats(modelContext: ModelContext) {
        let calendar = Calendar.current
        guard let cutoffDate = calendar.date(byAdding: .day, value: -30, to: Date()) else { return }
        
        let descriptor = FetchDescriptor<Conversation>(
            predicate: #Predicate<Conversation> { conv in
                conv.isTrashed && conv.trashedAt != nil
            }
        )
        
        do {
            let trashed = try modelContext.fetch(descriptor)
            var didPurge = false
            for conv in trashed {
                if let trashedAt = conv.trashedAt, trashedAt < cutoffDate {
                    ConnectionManager.shared.deleteCachedPreview(for: conv.id)
                    modelContext.delete(conv)
                    didPurge = true
                }
            }
            if didPurge {
                try modelContext.save()
                AppLogger.storage.info("Purged expired trashed chats older than 30 days.")
            }
        } catch {
            AppLogger.storage.error("Failed to purge expired trashed chats: \(error.localizedDescription, privacy: .private)")
        }
    }
}
