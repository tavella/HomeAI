import SwiftUI
import SwiftData

public struct MCPServersSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \MCPServerConfig.name) private var servers: [MCPServerConfig]
    
    @State private var mcpManager = MCPClientManager.shared
    @State private var showingAddServer = false
    @State private var serverToEdit: MCPServerConfig? = nil
    @State private var expandedToolListServerIDs: Set<UUID> = []
    
    private let softGreenTint = Color(red: 68/255, green: 162/255, blue: 96/255)
    
    public init() {}
    
    public var body: some View {
        LiquidGlassCard(
            icon: "externaldrive.connected.to.line.below",
            title: "MCP Servers",
            subtitle: "Connect NAS & local Streamable HTTP tool servers",
            tint: nil,
            headerTrailing: {
                Button {
                    showingAddServer = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("Add")
                    }
                    .font(.footnote)
                    .fontWeight(.medium)
                    .foregroundColor(.blue)
                }
                .glassButtonStyle()
                .accessibilityIdentifier("AddMCPServerButton")
            }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                if servers.isEmpty {
                    Text("No MCP servers configured. Add your Remote Storage MCP or local Streamable HTTP MCP endpoint (e.g., http://192.168.1.x:8442/mcp or https://192.168.1.x:8443/mcp) to give local models access to NAS tools.")
                        .font(.caption)
                        .foregroundColor(Color.themeSecondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 10) {
                        ForEach(servers) { server in
                            serverRow(for: server)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showingAddServer) {
            MCPServerEditorSheetView(serverToEdit: nil)
        }
        .sheet(item: $serverToEdit) { server in
            MCPServerEditorSheetView(serverToEdit: server)
        }
    }
    
    @ViewBuilder
    private func serverRow(for server: MCPServerConfig) -> some View {
        let state = mcpManager.connectionStates[server.id] ?? .disconnected
        let discoveredTools = mcpManager.discoveredToolsByServer[server.id] ?? []
        let enabledToolCount = discoveredTools.filter { server.isToolEnabled($0.name) }.count
        let isToolsExpanded = expandedToolListServerIDs.contains(server.id)
        
        VStack(alignment: .leading, spacing: 10) {
            // Header row: Name, Badges, Enable Toggle
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(server.name.isEmpty ? "MCP Server" : server.name)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundColor(Color.themeText)
                            .lineLimit(1)
                        
                        if server.allowSelfSignedTLS {
                            LiquidGlassBadge(text: "Self-Signed TLS", icon: "lock.trianglebadge.exclamationmark", tint: .orange)
                        }
                    }
                    
                    Text(server.endpointURLString)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(Color.themeSecondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                
                Spacer()
                
                Toggle("Enable \(server.name)", isOn: Binding(
                    get: { server.isEnabled },
                    set: { newValue in
                        server.isEnabled = newValue
                        try? modelContext.save()
                        if !newValue {
                            Task { await mcpManager.disconnect(serverID: server.id) }
                        }
                    }
                ))
                .labelsHidden()
                .tint(softGreenTint)
            }
            
            // Connection status & action buttons row
            HStack(spacing: 8) {
                connectionStatusBadge(state: state, isEnabled: server.isEnabled)
                
                Spacer()
                
                Button {
                    Task {
                        let snapshot = MCPServerSnapshot(from: server)
                        _ = try? await mcpManager.testConnection(for: snapshot)
                        if !(mcpManager.discoveredToolsByServer[server.id] ?? []).isEmpty {
                            expandedToolListServerIDs.insert(server.id)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if case .connecting = state {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "bolt.horizontal.circle")
                        }
                        Text("Test Connection")
                    }
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundColor(.blue)
                }
                .glassButtonStyle(tint: .blue)
                .disabled(state == .connecting)
                
                Button {
                    serverToEdit = server
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Color.themeText)
                        .frame(minWidth: 32, minHeight: 32)
                }
                .glassButtonStyle()
                .accessibilityLabel("Edit \(server.name)")
                
                Button(role: .destructive) {
                    deleteServer(server)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.red)
                        .frame(minWidth: 32, minHeight: 32)
                }
                .glassButtonStyle(tint: .red)
                .accessibilityLabel("Delete \(server.name)")
            }
            
            if case .error(let msg) = state {
                Text(msg)
                    .font(.caption2)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            // Discovered Tools collapsible list with individual enable/disable toggles
            if !discoveredTools.isEmpty {
                Divider()
                
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if isToolsExpanded {
                                    expandedToolListServerIDs.remove(server.id)
                                } else {
                                    expandedToolListServerIDs.insert(server.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isToolsExpanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                Text("Discovered Tools (\(enabledToolCount)/\(discoveredTools.count) enabled)")
                                    .font(.caption)
                                    .fontWeight(.semibold)
                            }
                            .foregroundColor(Color.themeText)
                        }
                        .buttonStyle(.plain)
                        
                        Spacer()
                        
                        if isToolsExpanded {
                            Button("Enable All") {
                                server.disabledToolNames = []
                                try? modelContext.save()
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.blue)
                            
                            Text("•")
                                .font(.caption2)
                                .foregroundColor(Color.themeSecondaryText)
                            
                            Button("Disable All") {
                                server.disabledToolNames = discoveredTools.map(\.name)
                                try? modelContext.save()
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.secondary)
                        }
                    }
                    
                    if isToolsExpanded {
                        VStack(spacing: 6) {
                            ForEach(discoveredTools) { tool in
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tool.name)
                                            .font(.system(.caption, design: .monospaced))
                                            .fontWeight(.semibold)
                                            .foregroundColor(Color.themeText)
                                        
                                        if let desc = tool.description, !desc.isEmpty {
                                            Text(desc)
                                                .font(.caption2)
                                                .foregroundColor(Color.themeSecondaryText)
                                                .lineLimit(2)
                                        }
                                    }
                                    
                                    Spacer(minLength: 8)
                                    
                                    Toggle("Enable \(tool.name)", isOn: Binding(
                                        get: { server.isToolEnabled(tool.name) },
                                        set: { isOn in
                                            server.setToolEnabled(isOn, toolName: tool.name)
                                            try? modelContext.save()
                                        }
                                    ))
                                    .labelsHidden()
                                    .tint(softGreenTint)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.primary.opacity(0.04))
                                )
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.themeSurfaceVariant)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.secondary.opacity(0.12), lineWidth: 0.75)
                )
        )
    }
    
    @ViewBuilder
    private func connectionStatusBadge(state: MCPConnectionState, isEnabled: Bool) -> some View {
        switch state {
        case .disconnected:
            LiquidGlassBadge(
                text: isEnabled ? "Not Connected" : "Disabled",
                icon: isEnabled ? "circle" : "pause.circle",
                tint: .secondary
            )
        case .connecting:
            LiquidGlassBadge(text: "Connecting...", icon: "arrow.triangle.2.circlepath", tint: .orange)
        case .connected(let toolCount):
            SoftGreenBadge(
                text: "Connected • \(toolCount) tool\(toolCount == 1 ? "" : "s")",
                icon: "checkmark.circle.fill"
            )
        case .error:
            LiquidGlassBadge(text: "Connection Failed", icon: "exclamationmark.triangle.fill", tint: .red)
        }
    }
    
    private func deleteServer(_ server: MCPServerConfig) {
        let serverID = server.id
        modelContext.delete(server)
        try? modelContext.save()
        Task {
            await mcpManager.disconnect(serverID: serverID)
            try? await KeychainManager.shared.deleteMCPBearerToken(for: serverID)
        }
    }
}

public struct MCPServerEditorSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    
    public let serverToEdit: MCPServerConfig?
    
    @State private var mcpManager = MCPClientManager.shared
    @State private var serverID: UUID
    @State private var nameInput: String
    @State private var endpointURLInput: String
    @State private var bearerTokenInput: String = ""
    @State private var isTokenVisible: Bool = false
    @State private var isEnabled: Bool
    @State private var allowSelfSignedTLS: Bool
    @State private var disabledToolNames: Set<String>
    
    @State private var isTesting: Bool = false
    @State private var testStatusMessage: String? = nil
    @State private var testDidFail: Bool = false
    @State private var discoveredTools: [MCPDiscoveredTool] = []
    @State private var saveErrorMessage: String? = nil
    
    public init(serverToEdit: MCPServerConfig?) {
        self.serverToEdit = serverToEdit
        _serverID = State(initialValue: serverToEdit?.id ?? UUID())
        _nameInput = State(initialValue: serverToEdit?.name ?? "")
        _endpointURLInput = State(initialValue: serverToEdit?.endpointURLString ?? "")
        _isEnabled = State(initialValue: serverToEdit?.isEnabled ?? true)
        _allowSelfSignedTLS = State(initialValue: serverToEdit?.allowSelfSignedTLS ?? false)
        _disabledToolNames = State(initialValue: Set(serverToEdit?.disabledToolNames ?? []))
        _discoveredTools = State(initialValue: serverToEdit.flatMap { MCPClientManager.shared.discoveredToolsByServer[$0.id] } ?? [])
    }
    
    private var isEndpointValid: Bool {
        let trimmed = endpointURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return true
    }
    
    public var body: some View {
        NavigationStack {
            Form {
                Section("Server Details") {
                    TextField("Name (e.g. Remote Storage MCP)", text: $nameInput)
                    
                    TextField("Endpoint URL (e.g. http://192.168.1.50:8442/mcp)", text: $endpointURLInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    
                    HStack(spacing: 8) {
                        if isTokenVisible {
                            TextField("Bearer Token (Saved in Keychain)", text: $bearerTokenInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("Bearer Token (Saved in Keychain)", text: $bearerTokenInput)
                        }
                        
                        Button {
                            isTokenVisible.toggle()
                        } label: {
                            Image(systemName: isTokenVisible ? "eye.slash" : "eye")
                                .foregroundColor(Color.themeSecondaryText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isTokenVisible ? "Hide Bearer token" : "Show Bearer token")
                    }
                    
                    Toggle("Enable Server", isOn: $isEnabled)
                    
                    Toggle(isOn: $allowSelfSignedTLS) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Allow Self-Signed TLS")
                            Text("Trust self-signed HTTPS certificates for this endpoint (e.g. port 8443).")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                
                Section("Connection & Tool Discovery") {
                    Button {
                        Task { await runConnectionTest() }
                    } label: {
                        HStack {
                            if isTesting {
                                ProgressView()
                                    .padding(.trailing, 4)
                                Text("Testing Connection...")
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                                Text("Test Connection")
                            }
                            Spacer()
                        }
                    }
                    .disabled(!isEndpointValid || isTesting)
                    
                    if let status = testStatusMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundColor(testDidFail ? .red : .green)
                    }
                    
                    if let saveErr = saveErrorMessage {
                        Text(saveErr)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }
                
                if !discoveredTools.isEmpty {
                    Section {
                        let enabledCount = discoveredTools.filter { !disabledToolNames.contains($0.name) }.count
                        HStack {
                            Text("\(enabledCount) of \(discoveredTools.count) tools enabled")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("Enable All") {
                                disabledToolNames.removeAll()
                            }
                            .font(.caption.weight(.semibold))
                            Button("Disable All") {
                                disabledToolNames = Set(discoveredTools.map(\.name))
                            }
                            .font(.caption.weight(.semibold))
                        }
                        
                        ForEach(discoveredTools) { tool in
                            Toggle(isOn: Binding(
                                get: { !disabledToolNames.contains(tool.name) },
                                set: { enabled in
                                    if enabled {
                                        disabledToolNames.remove(tool.name)
                                    } else {
                                        disabledToolNames.insert(tool.name)
                                    }
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tool.name)
                                        .font(.system(.subheadline, design: .monospaced))
                                        .fontWeight(.medium)
                                    if let desc = tool.description, !desc.isEmpty {
                                        Text(desc)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Discovered Tools (\(discoveredTools.count))")
                    } footer: {
                        Text("Disable tools you do not need to conserve your local LLM's context window.")
                    }
                }
            }
            .navigationTitle(serverToEdit == nil ? "Add MCP Server" : "Edit MCP Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await saveServer() }
                    }
                    .disabled(!isEndpointValid)
                }
            }
            .task {
                if let existingID = serverToEdit?.id {
                    bearerTokenInput = await KeychainManager.shared.getMCPBearerToken(for: existingID) ?? ""
                }
            }
        }
    }
    
    private func runConnectionTest() async {
        isTesting = true
        testStatusMessage = nil
        testDidFail = false
        
        let trimmedURL = endpointURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let snapshot = MCPServerSnapshot(
            id: serverID,
            name: trimmedName.isEmpty ? "MCP Server" : trimmedName,
            endpointURLString: trimmedURL,
            isEnabled: isEnabled,
            allowSelfSignedTLS: allowSelfSignedTLS,
            disabledToolNames: disabledToolNames
        )
        
        do {
            let tools = try await mcpManager.testConnection(
                for: snapshot,
                bearerTokenOverride: bearerTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            discoveredTools = tools
            testDidFail = false
            testStatusMessage = "Connected! Discovered \(tools.count) tool\(tools.count == 1 ? "" : "s")."
        } catch {
            testDidFail = true
            testStatusMessage = "Connection failed: \(error.localizedDescription)"
        }
        
        isTesting = false
    }
    
    private func saveServer() async {
        let trimmedName = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "MCP Server" : trimmedName
        let trimmedURL = endpointURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = bearerTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        
        let target: MCPServerConfig
        if let existing = serverToEdit {
            existing.name = finalName
            existing.endpointURLString = trimmedURL
            existing.isEnabled = isEnabled
            existing.allowSelfSignedTLS = allowSelfSignedTLS
            existing.disabledToolNames = Array(disabledToolNames).sorted()
            target = existing
        } else {
            let newServer = MCPServerConfig(
                id: serverID,
                name: finalName,
                endpointURLString: trimmedURL,
                isEnabled: isEnabled,
                allowSelfSignedTLS: allowSelfSignedTLS,
                disabledToolNames: Array(disabledToolNames).sorted()
            )
            modelContext.insert(newServer)
            target = newServer
        }
        
        let targetID = target.id
        do {
            try modelContext.save()
            try await KeychainManager.shared.saveMCPBearerToken(trimmedToken, for: targetID)
            if !isEnabled {
                await mcpManager.disconnect(serverID: targetID)
            }
            dismiss()
        } catch {
            saveErrorMessage = "Failed to save server configuration: \(error.localizedDescription)"
        }
    }
}
