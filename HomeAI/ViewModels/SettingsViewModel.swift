import Foundation
import SwiftUI
import SwiftData

@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published public var hostNameInput: String = ""
    @Published public var portInput: String = "8000"
    @Published public var apiKeyInput: String = ""
    @Published public var selectedModel: String = ""
    @Published public var selectedTheme: String = "system"
    
    @Published public var isFetchingModels: Bool = false
    @Published public var isModelActionLoading: Bool = false
    @Published public var loadingModelId: String? = nil
    @Published public var statusMessage: String? = nil
    @Published public var modelErrorMessage: String? = nil
    @Published public var isError: Bool = false
    
    private var testConnectionTask: Task<Void, Never>?
    
    public init() {
        let connection = ConnectionManager.shared
        self.hostNameInput = connection.hostName.isEmpty ? ConnectionManager.defaultHost : connection.hostName
        self.portInput = String(connection.port)
        self.apiKeyInput = connection.apiKey
        self.selectedModel = connection.selectedModelID
        self.selectedTheme = connection.appTheme
        
        Task { @MainActor [weak self] in
            await connection.ensureApiKeyLoaded()
            if let self = self, self.apiKeyInput.isEmpty && !connection.apiKey.isEmpty {
                self.apiKeyInput = connection.apiKey
            }
        }
    }
    
    deinit {
        testConnectionTask?.cancel()
    }
    
    public func saveSettings() {
        let connection = ConnectionManager.shared
        let rawHost = hostNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedHost = ConnectionManager.sanitizeHost(rawHost)
        let finalHost = trimmedHost.isEmpty ? ConnectionManager.defaultHost : trimmedHost
        
        // If user accidentally entered a port in the host field and portInput was empty, extract it
        if let comps = URLComponents(string: rawHost.contains("://") ? rawHost : "http://" + rawHost),
           let extractedPort = comps.port,
           portInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            portInput = String(extractedPort)
        }
        
        let parsedPort = Int(portInput.trimmingCharacters(in: .whitespacesAndNewlines)) ?? connection.port
        if finalHost == connection.lastSuccessfulHost && parsedPort == connection.lastSuccessfulPort && !connection.lastSuccessfulHost.isEmpty {
            connection.wasLastConnectionSuccessful = true
        } else if connection.hostName != finalHost || connection.port != parsedPort {
            connection.wasLastConnectionSuccessful = false
        }
        connection.hostName = finalHost
        connection.port = parsedPort
        connection.updateApiKey(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines))
        connection.selectedModelID = selectedModel
        if connection.appTheme != selectedTheme {
            connection.applyTheme(selectedTheme)
        }
        connection.hasConfiguredConnection = true
        AppLogger.settings.info("Saved settings configuration cleanly.")
    }
    
    public func startTestConnection(client: HomeAIClient? = nil) {
        cancelTestConnection()
        isFetchingModels = true
        statusMessage = nil
        isError = false
        testConnectionTask = Task {
            await testConnectionAndFetchModels(client: client, force: true)
        }
    }
    
    public func cancelTestConnection() {
        testConnectionTask?.cancel()
        testConnectionTask = nil
        ConnectionManager.shared.cancelTestConnection()
        isFetchingModels = false
        statusMessage = "Connection test cancelled."
        isError = false
    }
    
    public func testConnectionAndFetchModels(client: HomeAIClient? = nil, force: Bool = false) async {
        saveSettings()
        isFetchingModels = true
        statusMessage = nil
        isError = false
        
        await ConnectionManager.shared.testConnectionAndFetchModels(client: client, force: force)
        
        if Task.isCancelled || ConnectionManager.shared.lastErrorMessage == "Connection test cancelled." || self.statusMessage == "Connection test cancelled." {
            statusMessage = "Connection test cancelled."
            isError = false
            isFetchingModels = false
            return
        }
        
        if ConnectionManager.shared.isConnected {
            statusMessage = "Successfully connected to oMLX! \(ConnectionManager.shared.availableModels.count) model(s) available."
            isError = false
            if let loaded = ConnectionManager.shared.availableModels.first(where: { $0.isLoaded }) {
                selectedModel = loaded.id
                ConnectionManager.shared.selectedModelID = loaded.id
            } else if selectedModel.isEmpty, let first = ConnectionManager.shared.availableModels.first {
                selectedModel = first.id
                ConnectionManager.shared.selectedModelID = first.id
            }
        } else {
            statusMessage = ConnectionManager.shared.lastErrorMessage ?? "Connection failed. Please check host address and port."
            isError = true
        }
        isFetchingModels = false
    }
    
    public func refreshModels(client: HomeAIClient? = nil) async {
        guard !ConnectionManager.shared.hostName.isEmpty else { return }
        isFetchingModels = true
        modelErrorMessage = nil
        isError = false
        
        do {
            let client = client ?? HomeAIClient()
            let models = try await client.fetchModels()
            let mapped = models.map { model in
                var m = model
                if m.settings == nil {
                    m.settings = ConnectionManager.shared.settings(for: model.id)
                }
                return m
            }
            ConnectionManager.shared.availableModels = mapped
            ConnectionManager.shared.saveCachedModels(mapped)
            if let loaded = mapped.first(where: { $0.isLoaded }) {
                selectedModel = loaded.id
                ConnectionManager.shared.selectedModelID = loaded.id
            } else if selectedModel.isEmpty, let first = mapped.first {
                selectedModel = first.id
                ConnectionManager.shared.selectedModelID = first.id
            }
        } catch {
            modelErrorMessage = "Failed to refresh models: \(error.localizedDescription)"
            statusMessage = modelErrorMessage
            isError = true
        }
        isFetchingModels = false
    }
    
    public func applyPreset(_ preset: HostPreset) {
        let cleanHost = ConnectionManager.sanitizeHost(preset.hostname)
        let presetPort = preset.port
        let presetId = preset.id
        self.hostNameInput = cleanHost
        self.portInput = String(presetPort)
        
        Task {
            let key = await KeychainManager.shared.getPresetApiKey(for: presetId) ?? ""
            await MainActor.run {
                self.apiKeyInput = key
                let connection = ConnectionManager.shared
                if connection.hostName != cleanHost || connection.port != presetPort {
                    connection.wasLastConnectionSuccessful = false
                }
                self.saveSettings()
                ConnectionManager.shared.hasConfiguredConnection = true
            }
        }
    }
    
    public func loadModel(_ modelId: String) async {
        isModelActionLoading = true
        loadingModelId = modelId
        modelErrorMessage = nil
        isError = false
        
        let connection = ConnectionManager.shared
        let client = HomeAIClient()
        
        do {
            try await client.loadModel(modelId: modelId)
            connection.updateModelLoadedState(modelId: modelId, isLoaded: true)
            selectedModel = modelId
            connection.selectedModelID = modelId
            
            // Give oMLX a brief moment to update before running status refresh
            try? await Task.sleep(nanoseconds: 300_000_000)
            await connection.refreshModelStatuses(client: client)
            AppLogger.network.info("Successfully loaded model: \(modelId)")
        } catch {
            modelErrorMessage = "Failed to load model '\(modelId)': \(error.localizedDescription)"
            isError = true
            AppLogger.network.error("Error loading model \(modelId): \(error.localizedDescription, privacy: .private)")
        }
        
        isModelActionLoading = false
        loadingModelId = nil
    }
    
    public func unloadModel(_ modelId: String) async {
        isModelActionLoading = true
        loadingModelId = modelId
        modelErrorMessage = nil
        isError = false
        
        let connection = ConnectionManager.shared
        let client = HomeAIClient()
        
        do {
            try await client.unloadModel(modelId: modelId)
            connection.updateModelLoadedState(modelId: modelId, isLoaded: false)
            
            // If the unloaded model was the selected one, switch to another loaded model or clear
            try? await Task.sleep(nanoseconds: 300_000_000)
            await connection.refreshModelStatuses(client: client)
            
            if selectedModel == modelId {
                if let nextLoaded = connection.availableModels.first(where: { $0.isLoaded }) {
                    selectedModel = nextLoaded.id
                    connection.selectedModelID = nextLoaded.id
                }
            }
            AppLogger.network.info("Successfully unloaded model: \(modelId)")
        } catch {
            modelErrorMessage = "Failed to unload model '\(modelId)': \(error.localizedDescription)"
            isError = true
            AppLogger.network.error("Error unloading model \(modelId): \(error.localizedDescription, privacy: .private)")
        }
        
        isModelActionLoading = false
        loadingModelId = nil
    }
    
    public func deleteModel(_ modelId: String) async {
        isModelActionLoading = true
        loadingModelId = modelId
        modelErrorMessage = nil
        isError = false
        
        let connection = ConnectionManager.shared
        let client = HomeAIClient()
        
        do {
            try await client.deleteModel(modelId: modelId)
            await connection.testConnectionAndFetchModels(client: client, force: true)
            if selectedModel == modelId {
                selectedModel = connection.defaultModelID
            }
            AppLogger.network.info("Successfully deleted model: \(modelId)")
        } catch {
            modelErrorMessage = "Failed to delete model '\(modelId)': \(error.localizedDescription)"
            isError = true
            AppLogger.network.error("Error deleting model \(modelId): \(error.localizedDescription, privacy: .private)")
        }
        
        isModelActionLoading = false
        loadingModelId = nil
    }
}
