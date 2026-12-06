import Foundation
import SwiftUI

public enum HomeAIError: LocalizedError, Equatable {
    case invalidURL
    case serverUnreachable(String)
    case invalidResponse(Int)
    case serverError(Int, String)
    case parsingError(String)
    
    public var statusCode: Int? {
        switch self {
        case .invalidResponse(let code): return code
        case .serverError(let code, _): return code
        default: return nil
        }
    }
    
    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid oMLX server URL configured."
        case .serverUnreachable(let msg):
            return "Server unreachable: \(msg)"
        case .serverError(let code, let details):
            if code == 400 {
                return "Bad Request (400): \(details)"
            } else {
                return "Server error (\(code)): \(details)"
            }
        case .invalidResponse(let code):
            if code == 400 {
                return "Bad Request (400): The prompt or parameters were rejected by the model server (e.g. context length exceeded)."
            } else if code == 401 {
                return "Unauthorized (401): Please check your API key in Settings."
            } else if code == 403 {
                return "Forbidden (403): You do not have permission to access this resource."
            } else if code == 404 {
                return "Not Found (404): The requested endpoint or model does not exist on this oMLX host."
            } else {
                return "Unexpected HTTP status: \(code)"
            }
        case .parsingError(let msg):
            return "Failed to parse response: \(msg)"
        }
    }
}

@MainActor
public final class HomeAIClient {
    public var baseURL: URL { customBaseURL ?? ConnectionManager.shared.baseURL }
    public var apiKey: String { customApiKey ?? ConnectionManager.shared.apiKey }
    
    private static let mapLock = NSLock()
    private static var _aliasMap: [String: String] = [:]
    
    public static var aliasMap: [String: String] {
        get {
            mapLock.lock()
            defer { mapLock.unlock() }
            return _aliasMap
        }
        set {
            mapLock.lock()
            defer { mapLock.unlock() }
            _aliasMap = newValue
        }
    }
    
    public nonisolated static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 600
        configuration.waitsForConnectivity = true
        configuration.shouldUseExtendedBackgroundIdleMode = true
        return URLSession(configuration: configuration)
    }()
    
    public nonisolated static let streamingSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 180
        configuration.timeoutIntervalForResource = 1800
        configuration.waitsForConnectivity = true
        configuration.shouldUseExtendedBackgroundIdleMode = true
        return URLSession(configuration: configuration)
    }()
    
    private let customBaseURL: URL?
    private let customApiKey: String?
    private let session: URLSession
    private let streamingSession: URLSession
    
    public init(
        baseURL: URL? = nil,
        apiKey: String? = nil,
        session: URLSession? = nil,
        streamingSession: URLSession? = nil
    ) {
        self.customBaseURL = baseURL
        self.customApiKey = apiKey
        let resolvedSession = session ?? HomeAIClient.defaultSession
        self.session = resolvedSession
        if let streamingSession = streamingSession {
            self.streamingSession = streamingSession
        } else if let session = session, session !== HomeAIClient.defaultSession {
            self.streamingSession = session
        } else {
            self.streamingSession = HomeAIClient.streamingSession
        }
    }
    
    private func applyAuthorization(to request: inout URLRequest) {
        let sanitizedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitizedKey.isEmpty else { return }
        let targetURL = request.url ?? baseURL
        let scheme = targetURL.scheme?.lowercased() ?? ""
        let host = targetURL.host ?? ""
        guard scheme == "https" || ConnectionManager.isPrivateOrLocalAddress(host) else {
            AppLogger.security.warning("Suppressed API key transmission over cleartext HTTP to non-private host: \(host, privacy: .private)")
            return
        }
        request.addValue("Bearer \(sanitizedKey)", forHTTPHeaderField: "Authorization")
    }
    
    public func fetchModels() async throws -> [HomeAIModel] {
        try Task.checkCancellation()
        guard let scheme = baseURL.scheme?.lowercased(), (scheme == "http" || scheme == "https") else {
            AppLogger.network.error("HomeAIClient rejected invalid URL scheme")
            throw HomeAIError.invalidURL
        }
        
        let endpoint = baseURL.appendingPathComponent("models")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        applyAuthorization(to: &request)
        
        AppLogger.network.debug("Fetching models from endpoint: \(endpoint.absoluteString, privacy: .private)")
        
        let (data, response) = try await session.data(for: request)
        
        try Task.checkCancellation()
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw HomeAIError.serverUnreachable("Invalid network response")
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            AppLogger.network.error("Fetch models failed with status code: \(httpResponse.statusCode)")
            throw HomeAIError.invalidResponse(httpResponse.statusCode)
        }
        
        do {
            let modelsResponse = try JSONDecoder().decode(HomeAIModelsResponse.self, from: data)
            var rawModels = modelsResponse.modelList
            
            // Query oMLX admin/api/models if available to get rich per-model settings and aliases
            let adminModels = await fetchAdminModels()
            var adminModelsById: [String: HomeAIModel] = [:]
            if let adminList = adminModels {
                for m in adminList {
                    adminModelsById[m.id] = m
                    if let alias = m.settings?.modelAlias, !alias.isEmpty {
                        adminModelsById[alias] = m
                    }
                }
            }
            
            // If rawModels is empty but admin models were found, use admin models
            if rawModels.isEmpty, let adminList = adminModels, !adminList.isEmpty {
                rawModels = adminList
            }
            
            // Query oMLX / standard models/status endpoint to get precise loaded state
            let (loadedIds, statusEndpointFound) = (try? await fetchModelsStatusDetails()) ?? ([], false)
            try Task.checkCancellation()
            
            return rawModels.map { model in
                let adminMatch = adminModelsById[model.id] ?? adminModelsById[model.modelAlias ?? ""]
                let finalSettings = model.settings ?? adminMatch?.settings ?? ConnectionManager.shared.settings(for: model.id)
                let finalAlias = model.modelAlias ?? adminMatch?.settings?.modelAlias ?? finalSettings.modelAlias
                let isLoaded: Bool
                if statusEndpointFound {
                    let hasMatchingLoadedId = loadedIds.contains(model.id) ||
                        (finalAlias.map { loadedIds.contains($0) } ?? false) ||
                        (Self.aliasMap[model.id].map { loadedIds.contains($0) } ?? false) ||
                        (adminMatch != nil && loadedIds.contains(adminMatch!.id))
                    isLoaded = hasMatchingLoadedId
                } else {
                    isLoaded = model.isLoaded || loadedIds.contains(model.id) || (adminMatch?.isLoaded == true)
                }
                
                return HomeAIModel(
                    id: model.id,
                    displayName: model.displayName ?? adminMatch?.displayName,
                    format: model.format ?? adminMatch?.format,
                    architecture: model.architecture ?? adminMatch?.architecture,
                    sizeBytes: model.sizeBytes ?? adminMatch?.sizeBytes,
                    maxContextLength: model.maxContextLength ?? adminMatch?.maxContextLength ?? finalSettings.maxContextWindow,
                    loadedInstances: model.loadedInstances ?? adminMatch?.loadedInstances,
                    isOmlxLoaded: isLoaded,
                    loaded: isLoaded,
                    state: isLoaded ? "loaded" : "unloaded",
                    status: isLoaded ? "loaded" : "unloaded",
                    settings: finalSettings,
                    modelAlias: finalAlias
                )
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            AppLogger.network.error("Failed to decode models JSON: \(error.localizedDescription, privacy: .private)")
            throw HomeAIError.parsingError(error.localizedDescription)
        }
    }
    
    public func fetchModelsStatus() async throws -> Set<String> {
        let (loadedIds, _) = try await fetchModelsStatusDetails()
        return loadedIds
    }
    
    public func fetchModelsStatusDetails() async throws -> (loadedIds: Set<String>, endpointFound: Bool) {
        let baseWithoutV1 = baseURL.deletingLastPathComponent()
        let candidateEndpoints: [URL] = [
            baseURL.appendingPathComponent("models/status"),
            baseWithoutV1.appendingPathComponent("api/status"),
            baseWithoutV1.appendingPathComponent("api/v1/models/status"),
            baseWithoutV1.appendingPathComponent("admin/api/models/status"),
            baseURL.appendingPathComponent("models/loaded")
        ]
        
        var loadedIds = Set<String>()
        var discoveredAliases: [String: String] = [:]
        var endpointFound = false
        
        func parseItem(_ item: [String: Any]) {
            guard let id = item["id"] as? String ?? item["model"] as? String ?? item["name"] as? String else { return }
            let alias = item["model_alias"] as? String ?? item["alias"] as? String
            let sourceModelId = item["source_model_id"] as? String
            
            if let a = alias, !a.isEmpty {
                discoveredAliases[a] = id
                discoveredAliases[id] = a
            }
            if let s = sourceModelId, !s.isEmpty {
                discoveredAliases[s] = id
                discoveredAliases[id] = s
            }
            if let settings = item["settings"] as? [String: Any],
               let settingAlias = settings["model_alias"] as? String, !settingAlias.isEmpty {
                discoveredAliases[settingAlias] = id
                discoveredAliases[id] = settingAlias
            }
            
            var isLoaded = false
            if let loadedVal = item["loaded"] as? Bool {
                isLoaded = loadedVal
            } else if let omlxVal = item["_isOmlxLoaded"] as? Bool {
                isLoaded = omlxVal
            } else if let instances = item["loaded_instances"] as? [Any], !instances.isEmpty {
                isLoaded = true
            } else if let state = item["state"] as? String, state.lowercased() == "loaded" || state.lowercased() == "active" || state.lowercased() == "running" {
                isLoaded = true
            } else if let status = item["status"] as? String, status.lowercased() == "loaded" || status.lowercased() == "active" || status.lowercased() == "running" {
                isLoaded = true
            }
            
            if isLoaded {
                loadedIds.insert(id)
                if let a = alias, !a.isEmpty { loadedIds.insert(a) }
                if let s = sourceModelId, !s.isEmpty { loadedIds.insert(s) }
            }
        }
        
        for url in candidateEndpoints {
            try Task.checkCancellation()
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 4
            applyAuthorization(to: &request)
            
            guard let (data, response) = try? await session.data(for: request) else {
                if Task.isCancelled {
                    throw CancellationError()
                }
                continue
            }
            
            guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
                continue
            }
            
            if let json = try? JSONSerialization.jsonObject(with: data) {
                endpointFound = true
                if let dict = json as? [String: Any] {
                    if let array = (dict["models"] ?? dict["data"] ?? dict["loaded_models"]) as? [[String: Any]] {
                        for item in array {
                            parseItem(item)
                        }
                    } else if let loadedArray = (dict["loaded_models"] ?? dict["loaded"] ?? dict["models"]) as? [String] {
                        for id in loadedArray {
                            loadedIds.insert(id)
                            if let mapped = discoveredAliases[id] {
                                loadedIds.insert(mapped)
                            }
                        }
                    } else if let activeModel = (dict["active_model"] ?? dict["model"] ?? dict["active"]) as? String, !activeModel.isEmpty {
                        loadedIds.insert(activeModel)
                    } else {
                        parseItem(dict)
                    }
                } else if let array = json as? [[String: Any]] {
                    for item in array {
                        parseItem(item)
                    }
                } else if let stringArray = json as? [String] {
                    for id in stringArray {
                        loadedIds.insert(id)
                    }
                }
                break
            }
        }
        
        // Update static alias cache
        var currentMap = Self.aliasMap
        for (k, v) in discoveredAliases {
            currentMap[k] = v
        }
        Self.aliasMap = currentMap
        
        return (loadedIds, endpointFound)
    }
    
    public func fetchAdminModels() async -> [HomeAIModel]? {
        let baseWithoutV1 = baseURL.deletingLastPathComponent()
        let adminEndpoint = baseWithoutV1.appendingPathComponent("admin/api/models")
        var request = URLRequest(url: adminEndpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 5
        applyAuthorization(to: &request)
        
        guard let (data, response) = try? await session.data(for: request) else {
            return nil
        }
        
        guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
            return nil
        }
        
        if let modelsResponse = try? JSONDecoder().decode(HomeAIModelsResponse.self, from: data) {
            return modelsResponse.modelList
        }
        return nil
    }
    
    public func streamChatCompletions(
        messages: [ChatMessage],
        systemPrompt: String,
        model: String,
        webSearchContext: String? = nil,
        modelSettings: HomeAIModelSettings? = nil
    ) -> AsyncThrowingStream<String, Error> {
        let eventStream = streamChatEvents(
            messages: messages,
            systemPrompt: systemPrompt,
            model: model,
            webSearchContext: webSearchContext,
            modelSettings: modelSettings,
            enableTools: false
        )
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in eventStream {
                        if case .content(let text) = event {
                            continuation.yield(text)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
    
    public func streamChatEvents(
        messages: [ChatMessage],
        systemPrompt: String,
        model: String,
        webSearchContext: String? = nil,
        modelSettings: HomeAIModelSettings? = nil,
        enableTools: Bool = false,
        additionalTools: [[String: Any]] = []
    ) -> AsyncThrowingStream<SSEStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let scheme = baseURL.scheme?.lowercased(), (scheme == "http" || scheme == "https") else {
                        AppLogger.network.error("HomeAIClient stream rejected invalid URL scheme")
                        throw HomeAIError.invalidURL
                    }
                    
                    let endpoint = baseURL.appendingPathComponent("chat/completions")
                    var request = URLRequest(url: endpoint)
                    request.httpMethod = "POST"
                    request.timeoutInterval = 180
                    request.addValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.addValue("text/event-stream", forHTTPHeaderField: "Accept")
                    self.applyAuthorization(to: &request)
                    
                    // Build combined OpenAI tools list (Web Search + enabled MCP tools)
                    var combinedTools: [[String: Any]] = []
                    if enableTools {
                        combinedTools.append([
                            "type": "function",
                            "function": [
                                "name": "web_search",
                                "description": "Searches the live web or retrieves current weather and real-time facts.",
                                "parameters": [
                                    "type": "object",
                                    "properties": [
                                        "query": [
                                            "type": "string",
                                            "description": "The search query or weather location to look up."
                                        ]
                                    ],
                                    "required": ["query"]
                                ]
                            ]
                        ])
                    }
                    if !additionalTools.isEmpty {
                        combinedTools.append(contentsOf: additionalTools)
                    }
                    
                    // Add System Prompt & Web Search Grounding Context
                    var formattedMessages: [[String: Any]] = []
                    var combinedSystemPrompt = systemPrompt
                    if let searchContext = webSearchContext, !searchContext.isEmpty {
                        combinedSystemPrompt += "\n\n" + searchContext
                    }
                    
                    if !combinedSystemPrompt.isEmpty {
                        formattedMessages.append([
                            "role": "system",
                            "content": combinedSystemPrompt
                        ])
                    }
                    
                    // Determine target model's maxContextLength and respect user configured context window
                    let targetModel = ConnectionManager.shared.availableModels.first(where: {
                        $0.id == model || $0.modelAlias == model || $0.settings?.modelAlias == model ||
                        $0.id.hasSuffix("/" + model) || model.hasSuffix("/" + $0.id)
                    })
                    let targetSettings = modelSettings ?? ConnectionManager.shared.settings(for: model)
                    let rawMax = targetSettings.maxContextWindow ?? targetModel?.settings?.maxContextWindow ?? targetModel?.maxContextLength ?? 40960
                    let maxContext = rawMax > 1024 ? rawMax : 40960
                    
                    // Total prompt token budget: 75% of maxContext (reserving 25% for generation)
                    let totalPromptBudget = max(2048, Int(Double(maxContext) * 0.75))
                    
                    let systemPromptTokens = Self.estimateTokenCount(combinedSystemPrompt) + 4
                    var toolsSchemaTokens = 0
                    if !combinedTools.isEmpty,
                       let toolsData = try? JSONSerialization.data(withJSONObject: combinedTools),
                       let toolsStr = String(data: toolsData, encoding: .utf8) {
                        toolsSchemaTokens = Self.estimateTokenCount(toolsStr)
                    }
                    var budgetRemaining = max(1000, totalPromptBudget - systemPromptTokens - toolsSchemaTokens)
                    
                    // Filter out failed messages
                    let validMessages = messages.filter { msg in
                        if msg.isFailed { return false }
                        if msg.status == "FAILED" || msg.status == "ERROR" { return false }
                        if msg.role == .assistant && msg.content.hasPrefix("[Error generating response") { return false }
                        return true
                    }
                    let activeMessages = validMessages.isEmpty ? (messages.last.map { [$0] } ?? []) : validMessages
                    
                    if let currentMsg = activeMessages.last {
                        let currentTurnBudget = min(budgetRemaining, max(2048, Int(Double(budgetRemaining) * 0.65)))
                        let currentTurnDict = Self.formatMessage(currentMsg, isCurrentTurn: true, maxTokenBudget: currentTurnBudget)
                        let currentTurnTokens = Self.estimateMessageTokens(currentTurnDict)
                        budgetRemaining = max(0, budgetRemaining - currentTurnTokens)
                        
                        // Walk historical messages backwards from newest to oldest (sliding window)
                        var historicalDicts: [[String: Any]] = []
                        for histMsg in activeMessages.dropLast().reversed() {
                            let histBudget = min(1500, budgetRemaining)
                            if histBudget < 100 {
                                break
                            }
                            let histDict = Self.formatMessage(histMsg, isCurrentTurn: false, maxTokenBudget: histBudget)
                            let histTokens = Self.estimateMessageTokens(histDict)
                            if histTokens <= budgetRemaining {
                                historicalDicts.insert(histDict, at: 0)
                                budgetRemaining -= histTokens
                            } else {
                                AppLogger.chat.info("Pruned older message to keep total prompt within model context window limit (\(histTokens) exceeded remaining \(budgetRemaining))")
                                break
                            }
                        }
                        
                        formattedMessages.append(contentsOf: historicalDicts)
                        formattedMessages.append(currentTurnDict)
                    }
                    
                    // Global safeguard: clamp total prompt tokens to totalPromptBudget
                    var totalTokens = formattedMessages.reduce(0) { $0 + Self.estimateMessageTokens($1) }
                    while formattedMessages.count > 2 && totalTokens > totalPromptBudget {
                        let dropped = formattedMessages.remove(at: 1)
                        totalTokens -= Self.estimateMessageTokens(dropped)
                    }
                    
                    // If still over budget, truncate the current turn text
                    if totalTokens > totalPromptBudget, formattedMessages.count >= 2 {
                        let currentIdx = formattedMessages.count - 1
                        if let content = formattedMessages[currentIdx]["content"] as? String {
                            let allowedChars = max(500, (totalPromptBudget - systemPromptTokens) * 2)
                            if content.count > allowedChars {
                                formattedMessages[currentIdx]["content"] = String(content.prefix(allowedChars)) + "\n\n[Content truncated to fit context window]"
                            }
                        }
                    }
                    
                    // Ensure sliding window pruning never leaves orphaned role:"tool" or dangling tool_calls
                    formattedMessages = Self.sanitizeToolCallGroups(in: formattedMessages)
                    
                    var bodyDict: [String: Any] = [
                        "model": model,
                        "messages": formattedMessages,
                        "stream": true,
                        "stream_options": ["include_usage": true]
                    ]
                    
                    // Apply Model-specific Inference Settings
                    let settings = modelSettings ?? ConnectionManager.shared.settings(for: model)
                    if let temp = settings.temperature {
                        bodyDict["temperature"] = temp
                    }
                    if let topP = settings.topP {
                        bodyDict["top_p"] = topP
                    }
                    if let topK = settings.topK {
                        bodyDict["top_k"] = topK
                    }
                    if let minP = settings.minP {
                        bodyDict["min_p"] = minP
                    }
                    if let maxTokens = settings.maxTokens {
                        bodyDict["max_tokens"] = maxTokens
                    }
                    if let repetitionPenalty = settings.repetitionPenalty {
                        bodyDict["repetition_penalty"] = repetitionPenalty
                    }
                    if let presencePenalty = settings.presencePenalty {
                        bodyDict["presence_penalty"] = presencePenalty
                    }
                    
                    // Enable Tool Calling if requested or MCP tools are active
                    if !combinedTools.isEmpty {
                        bodyDict["tools"] = combinedTools
                        bodyDict["tool_choice"] = "auto"
                    }
                    
                    request.httpBody = try JSONSerialization.data(withJSONObject: bodyDict)
                    
                    let (asyncBytes, response) = try await streamingSession.bytes(for: request)
                    
                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw HomeAIError.serverUnreachable("Invalid network response")
                    }
                    
                    guard (200...299).contains(httpResponse.statusCode) else {
                        AppLogger.network.error("Stream completions failed with HTTP status: \(httpResponse.statusCode)")
                        
                        var errorBodyData = Data()
                        do {
                            for try await byte in asyncBytes {
                                errorBodyData.append(byte)
                                if errorBodyData.count >= 16384 { break }
                            }
                        } catch {
                            AppLogger.network.warning("Failed to collect error response bytes: \(error.localizedDescription, privacy: .private)")
                        }
                        
                        if let errorMsg = Self.parseErrorMessage(from: errorBodyData) {
                            AppLogger.network.error("Stream completions error detail: \(errorMsg, privacy: .private)")
                            throw HomeAIError.serverError(httpResponse.statusCode, errorMsg)
                        } else {
                            throw HomeAIError.invalidResponse(httpResponse.statusCode)
                        }
                    }
                    
                    var toolCallAccumulators: [Int: (id: String, name: String, arguments: String)] = [:]
                    var nextFallbackIndex = 0
                    
                    for try await line in asyncBytes.lines {
                        if Task.isCancelled { break }
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed == "data: [DONE]" {
                            break
                        }
                        guard let chunk = SSEParser.parseCompletionChunk(from: line) else {
                            continue
                        }
                        if let usage = chunk.usage {
                            continuation.yield(.usage(
                                promptTokens: usage.promptTokens,
                                completionTokens: usage.completionTokens,
                                totalTokens: usage.totalTokens
                            ))
                        }
                        guard let choice = chunk.choices.first else {
                            continue
                        }
                        if let content = choice.delta.content, !content.isEmpty {
                            continuation.yield(.content(content))
                        }
                        if let toolCalls = choice.delta.toolCalls {
                            for tc in toolCalls {
                                let idx = tc.index ?? nextFallbackIndex
                                if tc.index == nil {
                                    nextFallbackIndex += 1
                                }
                                var entry = toolCallAccumulators[idx] ?? (
                                    id: (tc.id?.isEmpty == false ? tc.id! : "call_\(idx)"),
                                    name: "",
                                    arguments: ""
                                )
                                if let tcId = tc.id, !tcId.isEmpty {
                                    entry.id = tcId
                                }
                                if let fnName = tc.function?.name, !fnName.isEmpty {
                                    entry.name += fnName
                                }
                                if let fnArgs = tc.function?.arguments, !fnArgs.isEmpty {
                                    entry.arguments += fnArgs
                                }
                                toolCallAccumulators[idx] = entry
                            }
                        }
                    }
                    
                    if !Task.isCancelled {
                        for idx in toolCallAccumulators.keys.sorted() {
                            if let entry = toolCallAccumulators[idx], !entry.name.isEmpty {
                                continuation.yield(.toolCall(name: entry.name, arguments: entry.arguments, id: entry.id))
                            }
                        }
                    }
                    
                    continuation.finish()
                } catch {
                    if !Task.isCancelled {
                        AppLogger.network.error("Stream connection error: \(error.localizedDescription, privacy: .private)")
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish()
                    }
                }
            }
            
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
    
    public static func parseErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errorObj = json["error"] as? [String: Any], let msg = errorObj["message"] as? String {
                return msg
            }
            if let msg = json["error"] as? String {
                return msg
            }
            if let detail = json["detail"] as? String {
                return detail
            }
            if let msg = json["message"] as? String {
                return msg
            }
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text.count > 250 ? String(text.prefix(250)) + "..." : text
        }
        return nil
    }
    
    /// Estimates the token count for a given text, accounting for high-density tabular/numeric/symbol data.
    nonisolated public static func estimateTokenCount(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let nonAlphanumeric = text.reduce(into: 0) { count, char in
            if !char.isLetter && !char.isWhitespace { count += 1 }
        }
        let symbolRatio = Double(nonAlphanumeric) / Double(text.count)
        // Tabular numeric/timestamp data in modern tokenizers runs at ~1.15 chars/token
        let charsPerToken: Double = symbolRatio > 0.20 ? 1.15 : 3.2
        return max(1, Int(ceil(Double(text.count) / charsPerToken)))
    }
    
    /// Estimates tokens for a dictionary message representation.
    public static func estimateMessageTokens(_ messageDict: [String: Any]) -> Int {
        var sum = 4
        if let content = messageDict["content"] as? String {
            sum += estimateTokenCount(content)
        } else if let parts = messageDict["content"] as? [[String: Any]] {
            for part in parts {
                if let text = part["text"] as? String {
                    sum += estimateTokenCount(text)
                } else if part["image_url"] != nil {
                    sum += 1000
                }
            }
        }
        if let toolCalls = messageDict["tool_calls"] as? [[String: Any]],
           let data = try? JSONSerialization.data(withJSONObject: toolCalls),
           let str = String(data: data, encoding: .utf8) {
            sum += estimateTokenCount(str)
        }
        return sum
    }
    
    /// Ensures sliding-window pruning never sends orphaned `role: "tool"` messages or dangling `tool_calls`.
    public static func sanitizeToolCallGroups(in messages: [[String: Any]]) -> [[String: Any]] {
        var result: [[String: Any]] = []
        var idx = 0
        
        if let first = messages.first, (first["role"] as? String) == "system" {
            result.append(first)
            idx = 1
        }
        
        while idx < messages.count {
            let msg = messages[idx]
            let role = (msg["role"] as? String) ?? ""
            
            // Drop any orphaned leading or stray tool result messages
            if role == "tool" {
                idx += 1
                continue
            }
            
            if role == "assistant",
               let toolCalls = msg["tool_calls"] as? [[String: Any]],
               !toolCalls.isEmpty {
                let expectedIDs = Set(toolCalls.compactMap { $0["id"] as? String }.filter { !$0.isEmpty })
                var toolResponses: [[String: Any]] = []
                var j = idx + 1
                while j < messages.count, (messages[j]["role"] as? String) == "tool" {
                    toolResponses.append(messages[j])
                    j += 1
                }
                let presentIDs = Set(toolResponses.compactMap { $0["tool_call_id"] as? String }.filter { !$0.isEmpty })
                let isCompleteGroup = !toolResponses.isEmpty && (expectedIDs.isEmpty || expectedIDs.isSubset(of: presentIDs))
                
                if isCompleteGroup {
                    result.append(msg)
                    result.append(contentsOf: toolResponses)
                } else if let content = msg["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    var stripped = msg
                    stripped.removeValue(forKey: "tool_calls")
                    result.append(stripped)
                }
                idx = j
                continue
            }
            
            result.append(msg)
            idx += 1
        }
        
        return result
    }
    
    /// Formats a single ChatMessage into the OpenAI dictionary payload, compacting attachments and content
    /// based on whether it is the active turn or an older historical turn.
    public static func formatMessage(
        _ msg: ChatMessage,
        isCurrentTurn: Bool,
        maxTokenBudget: Int
    ) -> [String: Any] {
        var messageDict: [String: Any] = [
            "role": msg.roleRaw
        ]
        
        if msg.role == .tool {
            messageDict["tool_call_id"] = msg.toolCallId ?? ""
            if let toolName = msg.name, !toolName.isEmpty {
                messageDict["name"] = toolName
            }
            let toolBudget = isCurrentTurn ? max(600, maxTokenBudget) : 400
            let processedOutput = DiagnosticDataProcessor.processContent(msg.content, maxTokenBudget: toolBudget)
            messageDict["content"] = processedOutput
            return messageDict
        }
        
        if msg.role == .assistant,
           let toolCallsJson = msg.toolCallsJson,
           let tcData = toolCallsJson.data(using: .utf8),
           let toolCalls = try? JSONSerialization.jsonObject(with: tcData) as? [[String: Any]],
           !toolCalls.isEmpty {
            messageDict["tool_calls"] = toolCalls
        }
        
        let hasDirectImage = (msg.imageData != nil)
        let imageAttachments = msg.attachments.filter { $0.attachmentType == .image && $0.base64Data != nil }
        let textAttachments = msg.attachments.filter { $0.attachmentType == .document && $0.extractedText != nil }
        
        if hasDirectImage || !imageAttachments.isEmpty {
            var contentParts: [[String: Any]] = []
            if !msg.content.isEmpty {
                let processedContent = DiagnosticDataProcessor.processContent(msg.content, maxTokenBudget: max(300, maxTokenBudget / 2))
                contentParts.append([
                    "type": "text",
                    "text": processedContent
                ])
            }
            if imageAttachments.isEmpty, let directData = msg.imageData {
                let b64 = directData.base64EncodedString()
                contentParts.append([
                    "type": "image_url",
                    "image_url": [
                        "url": "data:image/jpeg;base64,\(b64)"
                    ]
                ])
            }
            for img in imageAttachments {
                if let b64 = img.base64Data {
                    contentParts.append([
                        "type": "image_url",
                        "image_url": [
                            "url": "data:image/jpeg;base64,\(b64)"
                        ]
                    ])
                }
            }
            messageDict["content"] = contentParts
        } else {
            var processedContent = msg.content
            if DiagnosticDataProcessor.isTabularOrCSV(text: processedContent) || processedContent.count > 1500 {
                let textBudget = isCurrentTurn ? min(2000, maxTokenBudget) : 500
                processedContent = DiagnosticDataProcessor.processContent(processedContent, maxTokenBudget: textBudget)
            }
            
            var fullContent = processedContent
            if isCurrentTurn {
                for doc in textAttachments {
                    if let text = doc.extractedText {
                        let docBudget = min(4000, max(1000, maxTokenBudget / max(1, textAttachments.count)))
                        let processedDoc = DiagnosticDataProcessor.processContent(text, maxTokenBudget: docBudget)
                        fullContent += "\n\n[Attachment: \(doc.fileName)]\n\(processedDoc)"
                    }
                }
            } else {
                // Historical turns: summarize or heavily compress attachments to prevent context explosion
                for doc in textAttachments {
                    if let text = doc.extractedText {
                        if text.count > 1000 || DiagnosticDataProcessor.isTabularOrCSV(text: text) {
                            fullContent += "\n\n[Attachment: \(doc.fileName) (tabular data omitted from prior turn to conserve context window)]"
                        } else {
                            let processedDoc = DiagnosticDataProcessor.processContent(text, maxTokenBudget: 300)
                            fullContent += "\n\n[Attachment: \(doc.fileName)]\n\(processedDoc)"
                        }
                    }
                }
            }
            messageDict["content"] = fullContent
        }
        
        return messageDict
    }
    
    /// Evaluates if a conversation's prompt payload will exceed the configured context window.
    public static func evaluatePrompt(
        messages: [ChatMessage],
        systemPrompt: String,
        model: String,
        webSearchContext: String? = nil,
        modelSettings: HomeAIModelSettings? = nil
    ) -> (totalTokens: Int, maxContext: Int, willExceed: Bool) {
        let settings = modelSettings ?? ConnectionManager.shared.settings(for: model)
        let targetModel = ConnectionManager.shared.availableModels.first(where: {
            $0.id == model || $0.modelAlias == model || $0.settings?.modelAlias == model ||
            $0.id.hasSuffix("/" + model) || model.hasSuffix("/" + $0.id)
        })
        let rawMax = settings.maxContextWindow ?? targetModel?.settings?.maxContextWindow ?? targetModel?.maxContextLength ?? 40960
        let maxContext = rawMax > 1024 ? rawMax : 40960
        
        var combined = systemPrompt
        if let s = webSearchContext, !s.isEmpty { combined += "\n\n" + s }
        var tokens = estimateTokenCount(combined) + 4
        
        let validMessages = messages.filter { !$0.isFailed && $0.status != "FAILED" && $0.status != "ERROR" }
        for (idx, msg) in validMessages.enumerated() {
            let isCurrent = idx == validMessages.count - 1
            let dict = formatMessage(msg, isCurrentTurn: isCurrent, maxTokenBudget: 4000)
            tokens += estimateMessageTokens(dict)
        }
        
        let outputReservation = settings.maxTokens ?? 2048
        let willExceed = (tokens + outputReservation) > maxContext
        return (totalTokens: tokens, maxContext: maxContext, willExceed: willExceed)
    }
    
    private func executeModelAction(targetId: String, action: String, timeout: TimeInterval) async throws {
        guard let encodedId = targetId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw HomeAIError.invalidURL
        }
        
        let primaryEndpoint = baseURL.appendingPathComponent("models").appendingPathComponent(encodedId).appendingPathComponent(action)
        var request = URLRequest(url: primaryEndpoint)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = timeout
        applyAuthorization(to: &request)
        
        let body = ["model": targetId]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (_, response) = try await session.data(for: request)
        if let httpResponse = response as? HTTPURLResponse {
            if (200...299).contains(httpResponse.statusCode) {
                return
            }
            
            // If primary endpoint returns 404 or 405, try fallback endpoints
            if httpResponse.statusCode == 404 || httpResponse.statusCode == 405 {
                let fallbackEndpoints = [
                    baseURL.appendingPathComponent("models").appendingPathComponent(action),
                    baseURL.deletingLastPathComponent().appendingPathComponent("api/v1/models").appendingPathComponent(action),
                    baseURL.deletingLastPathComponent().appendingPathComponent("admin/api/models").appendingPathComponent(encodedId).appendingPathComponent(action),
                    baseURL.deletingLastPathComponent().appendingPathComponent("api/models").appendingPathComponent(encodedId).appendingPathComponent(action)
                ]
                
                for fallbackURL in fallbackEndpoints {
                    var fallbackReq = URLRequest(url: fallbackURL)
                    fallbackReq.httpMethod = "POST"
                    fallbackReq.addValue("application/json", forHTTPHeaderField: "Content-Type")
                    fallbackReq.timeoutInterval = timeout
                    applyAuthorization(to: &fallbackReq)
                    fallbackReq.httpBody = request.httpBody
                    
                    if let (_, fbResp) = try? await session.data(for: fallbackReq),
                       let fbHttp = fbResp as? HTTPURLResponse,
                       (200...299).contains(fbHttp.statusCode) {
                        return
                    }
                }
            }
            
            throw HomeAIError.invalidResponse(httpResponse.statusCode)
        }
        
        throw HomeAIError.serverUnreachable("Invalid network response")
    }
    
    public func loadModel(modelId: String) async throws {
        if let (statusSet, endpointFound) = try? await fetchModelsStatusDetails(), endpointFound {
            let isLoaded = statusSet.contains(modelId) ||
                (Self.aliasMap[modelId].map { statusSet.contains($0) } ?? false)
            if isLoaded {
                AppLogger.network.info("Model '\(modelId)' is already loaded on server; skipping load request.")
                return
            }
        }
        
        do {
            try await executeModelAction(targetId: modelId, action: "load", timeout: 60)
        } catch HomeAIError.invalidResponse(let code) where code == 404 || code == 405 {
            if let mapped = Self.aliasMap[modelId], mapped != modelId {
                AppLogger.network.info("Retrying load for model '\(modelId)' using mapped target '\(mapped)'")
                try await executeModelAction(targetId: mapped, action: "load", timeout: 60)
                return
            }
            throw HomeAIError.invalidResponse(code)
        }
    }
    
    public func unloadModel(modelId: String) async throws {
        if let (statusSet, endpointFound) = try? await fetchModelsStatusDetails(), endpointFound {
            let isLoaded = statusSet.contains(modelId) ||
                (Self.aliasMap[modelId].map { statusSet.contains($0) } ?? false)
            if !isLoaded {
                AppLogger.network.info("Model '\(modelId)' is already unloaded on server; skipping unload request.")
                return
            }
        }
        
        do {
            try await executeModelAction(targetId: modelId, action: "unload", timeout: 30)
        } catch HomeAIError.invalidResponse(let code) where code == 404 || code == 405 {
            if let mapped = Self.aliasMap[modelId], mapped != modelId {
                AppLogger.network.info("Retrying unload for model '\(modelId)' using mapped target '\(mapped)'")
                try await executeModelAction(targetId: mapped, action: "unload", timeout: 30)
                return
            }
            throw HomeAIError.invalidResponse(code)
        } catch HomeAIError.invalidResponse(let code) where code == 400 {
            AppLogger.network.info("HTTP 400 on unload; model '\(modelId)' is already unloaded. Handled gracefully.")
            return
        }
    }
    
    public func deleteModel(modelId: String) async throws {
        guard let encodedId = modelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw HomeAIError.invalidURL
        }
        let shortName = modelId.components(separatedBy: "/").last?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? encodedId
        
        let primaryEndpoint = baseURL.appendingPathComponent("models").appendingPathComponent(encodedId)
        var request = URLRequest(url: primaryEndpoint)
        request.httpMethod = "DELETE"
        request.timeoutInterval = 30
        applyAuthorization(to: &request)
        
        let (_, response) = try await session.data(for: request)
        if let httpResponse = response as? HTTPURLResponse {
            if (200...299).contains(httpResponse.statusCode) {
                return
            }
            
            // If primary endpoint returns 404 or 405, try fallback endpoints (such as oMLX /admin/api/hf/models)
            if httpResponse.statusCode == 404 || httpResponse.statusCode == 405 {
                let baseWithoutV1 = baseURL.deletingLastPathComponent()
                let fallbackEndpoints: [URL] = [
                    baseWithoutV1.appendingPathComponent("admin/api/hf/models").appendingPathComponent(shortName),
                    baseWithoutV1.appendingPathComponent("admin/api/hf/models").appendingPathComponent(encodedId),
                    baseWithoutV1.appendingPathComponent("admin/api/models").appendingPathComponent(encodedId),
                    baseWithoutV1.appendingPathComponent("admin/api/models").appendingPathComponent(shortName),
                    baseURL.appendingPathComponent("models").appendingPathComponent(encodedId).appendingPathComponent("delete"),
                    baseURL.appendingPathComponent("models/delete"),
                    baseURL.deletingLastPathComponent().appendingPathComponent("api/v1/models").appendingPathComponent(encodedId)
                ]
                
                for fallbackURL in fallbackEndpoints {
                    var fallbackReq = URLRequest(url: fallbackURL)
                    fallbackReq.httpMethod = "DELETE"
                    fallbackReq.timeoutInterval = 30
                    applyAuthorization(to: &fallbackReq)
                    if let (_, fbResp) = try? await session.data(for: fallbackReq),
                       let fbHttp = fbResp as? HTTPURLResponse,
                       (200...299).contains(fbHttp.statusCode) {
                        return
                    }
                }
            }
            
            throw HomeAIError.invalidResponse(httpResponse.statusCode)
        }
        
        throw HomeAIError.serverUnreachable("Invalid network response")
    }

    public func updateModelSettings(modelId: String, settings: HomeAIModelSettings) async throws -> HomeAIModelSettings {
        try Task.checkCancellation()
        
        let targetId = Self.aliasMap[modelId] ?? modelId
        guard let encodedId = targetId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw HomeAIError.invalidURL
        }
        
        let baseWithoutV1 = baseURL.deletingLastPathComponent()
        let primaryEndpoint = baseWithoutV1.appendingPathComponent("admin/api/models").appendingPathComponent(encodedId).appendingPathComponent("settings")
        
        var request = URLRequest(url: primaryEndpoint)
        request.httpMethod = "PUT"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        applyAuthorization(to: &request)
        
        request.httpBody = try JSONEncoder().encode(settings)
        
        let (data, response) = try await session.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw HomeAIError.serverUnreachable("Invalid network response")
        }
        
        if (200...299).contains(httpResponse.statusCode) {
            let decoded = try? JSONDecoder().decode(OMLXUpdateSettingsResponse.self, from: data)
            let updatedSettings = decoded?.settings ?? settings
            await MainActor.run {
                ConnectionManager.shared.saveModelSettings(for: modelId, settings: updatedSettings)
                ConnectionManager.shared.saveModelSettings(for: targetId, settings: updatedSettings)
            }
            return updatedSettings
        }
        
        // If 404 and we haven't tried the alternative ID yet
        if httpResponse.statusCode == 404 && targetId != modelId {
            if let altEncoded = modelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
                let altEndpoint = baseWithoutV1.appendingPathComponent("admin/api/models").appendingPathComponent(altEncoded).appendingPathComponent("settings")
                var altReq = request
                altReq.url = altEndpoint
                if let (altData, altResp) = try? await session.data(for: altReq),
                   let altHttp = altResp as? HTTPURLResponse,
                   (200...299).contains(altHttp.statusCode) {
                    let decoded = try? JSONDecoder().decode(OMLXUpdateSettingsResponse.self, from: altData)
                    let updatedSettings = decoded?.settings ?? settings
                    await MainActor.run {
                        ConnectionManager.shared.saveModelSettings(for: modelId, settings: updatedSettings)
                    }
                    return updatedSettings
                }
            }
        }
        
        throw HomeAIError.invalidResponse(httpResponse.statusCode)
    }
    
    public func fetchModelProfiles(modelId: String) async throws -> [OMLXProfile] {
        try Task.checkCancellation()
        let targetId = Self.aliasMap[modelId] ?? modelId
        guard let encodedId = targetId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw HomeAIError.invalidURL
        }
        
        let baseWithoutV1 = baseURL.deletingLastPathComponent()
        let endpoint = baseWithoutV1.appendingPathComponent("admin/api/models").appendingPathComponent(encodedId).appendingPathComponent("profiles")
        
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        applyAuthorization(to: &request)
        
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
            return []
        }
        
        let decoded = try JSONDecoder().decode(OMLXProfilesResponse.self, from: data)
        return decoded.profiles ?? []
    }
    
    public func applyModelProfile(modelId: String, profileName: String) async throws -> HomeAIModelSettings {
        try Task.checkCancellation()
        let targetId = Self.aliasMap[modelId] ?? modelId
        guard let encodedId = targetId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let encodedProfile = profileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw HomeAIError.invalidURL
        }
        
        let baseWithoutV1 = baseURL.deletingLastPathComponent()
        let endpoint = baseWithoutV1.appendingPathComponent("admin/api/models").appendingPathComponent(encodedId).appendingPathComponent("profiles").appendingPathComponent(encodedProfile).appendingPathComponent("apply")
        
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        applyAuthorization(to: &request)
        
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
            throw HomeAIError.invalidResponse((response as? HTTPURLResponse)?.statusCode ?? 500)
        }
        
        let decoded = try? JSONDecoder().decode(OMLXUpdateSettingsResponse.self, from: data)
        if let updated = decoded?.settings {
            await MainActor.run {
                ConnectionManager.shared.saveModelSettings(for: modelId, settings: updated)
                ConnectionManager.shared.saveModelSettings(for: targetId, settings: updated)
            }
            return updated
        }
        return ConnectionManager.shared.settings(for: modelId)
    }
    
    public func resetModelSettings(modelId: String) async throws -> HomeAIModelSettings {
        try Task.checkCancellation()
        let targetId = Self.aliasMap[modelId] ?? modelId
        guard let encodedId = targetId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw HomeAIError.invalidURL
        }
        
        let baseWithoutV1 = baseURL.deletingLastPathComponent()
        let endpoint = baseWithoutV1.appendingPathComponent("admin/api/models").appendingPathComponent(encodedId).appendingPathComponent("settings/reset")
        
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        applyAuthorization(to: &request)
        
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
            throw HomeAIError.invalidResponse((response as? HTTPURLResponse)?.statusCode ?? 500)
        }
        
        let decoded = try? JSONDecoder().decode(OMLXUpdateSettingsResponse.self, from: data)
        let updated = decoded?.settings ?? HomeAIModelSettings(modelAlias: modelId)
        await MainActor.run {
            ConnectionManager.shared.saveModelSettings(for: modelId, settings: updated)
            ConnectionManager.shared.saveModelSettings(for: targetId, settings: updated)
        }
        return updated
    }
}
