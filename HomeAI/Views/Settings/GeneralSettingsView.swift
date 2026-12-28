import SwiftUI

public struct GeneralSettingsView: View {
    @ObservedObject public var viewModel: SettingsViewModel
    @ObservedObject private var connection = ConnectionManager.shared
    @ObservedObject private var cloudKitMonitor = CloudKitSyncMonitor.shared
    @Environment(\.modelContext) private var modelContext
    @State private var showingDeletedChats = false
    @State private var exportFileURL: URL? = nil
    @State private var showingImportPicker = false
    @State private var importAlertMessage: String? = nil
    
    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }
    
    public var body: some View {
        VStack(spacing: 16) {
            // Appearance Theme Card
            LiquidGlassCard(
                icon: "circle.lefthalf.filled",
                title: "Appearance",
                subtitle: "Customize interface theme and palette",
                tint: nil,
                headerTrailing: {
                    Button {
                        viewModel.selectedTheme = "system"
                        connection.applyTheme("system")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "circle.lefthalf.filled")
                            Text("Auto")
                        }
                        .font(.footnote)
                        .fontWeight(.medium)
                        .foregroundColor(.blue)
                    }
                    .glassButtonStyle()
                }
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Theme Mode", selection: $viewModel.selectedTheme) {
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                        Text("Navy").tag("warm_navy")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: viewModel.selectedTheme) { _, newTheme in
                        connection.applyTheme(newTheme)
                    }
                    
                    Text("Auto matches your system appearance. Warm Navy activates our custom midnight indigo glass palette.")
                        .font(.caption2)
                        .foregroundColor(Color.themeSecondaryText)
                }
            }
            
            // Advanced Chat Options Card
            LiquidGlassCard(
                icon: "sparkles",
                title: "Advanced Chat Options",
                subtitle: "On-device intelligence & search tools",
                tint: nil
            ) {
                VStack(spacing: 12) {
                    Toggle(isOn: connection.$isScreenshotsEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show Conversation Previews")
                                .font(.subheadline)
                                .foregroundColor(Color.themeText)
                            Text("Generate rich dynamic snapshots for conversations")
                                .font(.caption2)
                                .foregroundColor(Color.themeSecondaryText)
                        }
                    }
                    
                    Divider()
                    
                    Toggle(isOn: connection.$isWebSearchEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enable Web Search Tool")
                                .font(.subheadline)
                                .foregroundColor(Color.themeText)
                            Text("Allow models to fetch real-time facts via DuckDuckGo")
                                .font(.caption2)
                                .foregroundColor(Color.themeSecondaryText)
                        }
                    }
                }
            }
            
            // Deleted Chats & Retention Card
            LiquidGlassCard(
                icon: "trash",
                title: "Deleted Chats",
                subtitle: "Manage trashed chats and 30-day retention",
                tint: nil
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Conversations moved to trash are synced across your iCloud devices and automatically purged after 30 days.")
                        .font(.caption)
                        .foregroundColor(Color.themeSecondaryText)
                    
                    Button {
                        showingDeletedChats = true
                    } label: {
                        HStack {
                            Image(systemName: "trash")
                            Text("Manage Deleted Chats")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(Color.themeSecondaryText)
                        }
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundColor(.blue)
                    }
                    .glassButtonStyle()
                }
            }
            
            // Data Transfer Card (Android Phase 4.5 parity: iOS ↔ Android JSON bridge)
            LiquidGlassCard(
                icon: "arrow.up.arrow.down",
                title: "Data Transfer",
                subtitle: "Export and import conversations as JSON",
                tint: nil
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Export all conversations (including trashed) to a JSON file, or merge chats from an export file — compatible with the HomeAndI Android app. Attachment files are referenced by name only.")
                        .font(.caption)
                        .foregroundColor(Color.themeSecondaryText)

                    Button {
                        exportConversations()
                    } label: {
                        HStack {
                            Image(systemName: "square.and.arrow.up")
                            Text("Export Conversations")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(Color.themeSecondaryText)
                        }
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundColor(.blue)
                    }
                    .glassButtonStyle()

                    Button {
                        showingImportPicker = true
                    } label: {
                        HStack {
                            Image(systemName: "square.and.arrow.down")
                            Text("Import Conversations")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(Color.themeSecondaryText)
                        }
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundColor(.blue)
                    }
                    .glassButtonStyle()
                }
            }

            // App Diagnostics and System
            LiquidGlassCard(
                icon: "info.circle",
                title: "App Diagnostics & System",
                subtitle: "Local-First private architecture",
                tint: nil
            ) {
                VStack(spacing: 10) {
                    diagnosticRow(title: "Target Device", value: UIDevice.current.name)
                    Divider()
                    diagnosticRow(title: "Target OS", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                    Divider()
                    diagnosticRow(
                        title: "HomeAI Version",
                        value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
                    )
                    Divider()
                    diagnosticRow(title: "Engine Mode", value: "Local-First & Private")
                }
            }
            
            // iCloud Sync Diagnostics Card
            LiquidGlassCard(
                icon: "icloud",
                title: "iCloud Sync Diagnostics",
                subtitle: "Cross-device synchronization state",
                tint: nil,
                headerTrailing: {
                    Button {
                        Task {
                            await cloudKitMonitor.checkAccountStatus()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                            Text("Refresh")
                        }
                        .font(.footnote)
                        .fontWeight(.medium)
                        .foregroundColor(.blue)
                    }
                    .glassButtonStyle()
                }
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("CloudKit Mode")
                            .font(.subheadline)
                            .foregroundColor(Color.themeText)
                        Spacer()
                        if cloudKitMonitor.isUsingCloudKit {
                            Text("Active (Private CloudKit)")
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .foregroundColor(.green)
                        } else {
                            Text("Local Storage Only")
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .foregroundColor(.orange)
                        }
                    }
                    
                    Divider()
                    
                    HStack {
                        Text("Container ID")
                            .font(.subheadline)
                            .foregroundColor(Color.themeText)
                        Spacer()
                        Text(cloudKitMonitor.containerID)
                            .font(.caption)
                            .foregroundColor(Color.themeSecondaryText)
                    }
                    
                    Divider()
                    
                    HStack {
                        Text("iCloud Account")
                            .font(.subheadline)
                            .foregroundColor(Color.themeText)
                        Spacer()
                        Text(cloudKitMonitor.accountStatusDescription)
                            .font(.caption)
                            .foregroundColor(cloudKitMonitor.isAccountAvailable ? .green : .red)
                            .multilineTextAlignment(.trailing)
                    }
                    
                    if let error = cloudKitMonitor.lastInitializationError {
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Initialization Error:")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundColor(.red)
                            Text(error)
                                .font(.caption2)
                                .foregroundColor(Color.themeSecondaryText)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingDeletedChats) {
            DeletedChatsView()
        }
        .sheet(isPresented: Binding(
            get: { exportFileURL != nil },
            set: { if !$0 { exportFileURL = nil } }
        )) {
            if let url = exportFileURL {
                ShareSheet(activityItems: [url])
            }
        }
        .sheet(isPresented: $showingImportPicker) {
            DocumentPicker(
                onDocumentPicked: { url in importConversations(from: url) },
                allowedContentTypes: [.json]
            )
        }
        .alert(
            "Import Conversations",
            isPresented: Binding(
                get: { importAlertMessage != nil },
                set: { if !$0 { importAlertMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { importAlertMessage = nil }
        } message: {
            Text(importAlertMessage ?? "")
        }
        .task {
            await cloudKitMonitor.checkAccountStatus()
        }
    }

    private func exportConversations() {
        do {
            let json = try ConversationExportImport().exportToJSON(modelContext: modelContext)
            let timestamp = Int(Date().timeIntervalSince1970)
            let fileName = "\(ExportFormat.fileNamePrefix)-\(timestamp).json"
            exportFileURL = DocumentExporter.shared.createTemporaryFile(content: json, fileName: fileName)
            if exportFileURL == nil {
                importAlertMessage = "Export failed: could not write the export file."
            }
        } catch {
            importAlertMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importConversations(from url: URL) {
        do {
            let json = try String(contentsOf: url, encoding: .utf8)
            let report = try ConversationExportImport().importFromJSON(json, modelContext: modelContext)
            importAlertMessage = """
                Imported \(report.importedSessions) session(s) (\(report.importedMessages) messages), \
                remapped \(report.remappedSessions) conflicting session(s), \
                skipped \(report.skippedDuplicates) duplicate(s).
                """
        } catch {
            importAlertMessage = "Import failed: \(error.localizedDescription)"
        }
    }
    
    @ViewBuilder
    private func diagnosticRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.footnote)
                .foregroundColor(Color.themeSecondaryText)
            Spacer()
            Text(value)
                .font(.footnote)
                .fontWeight(.medium)
                .foregroundColor(Color.themeText)
        }
    }
}
