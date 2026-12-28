import Foundation

public struct LoadedInstance: Codable, Hashable {
    public let id: String
    public let memoryBytes: Int64?
    public let activeRequests: Int?
    
    public init(id: String, memoryBytes: Int64? = nil, activeRequests: Int? = nil) {
        self.id = id
        self.memoryBytes = memoryBytes
        self.activeRequests = activeRequests
    }
}

public struct HomeAIModel: Identifiable, Codable, Hashable {
    public typealias LoadedInstance = HomeAI.LoadedInstance
    
    public let id: String
    public let displayName: String?
    public let format: String?
    public let architecture: String?
    public let sizeBytes: Int64?
    public let maxContextLength: Int?
    public let loadedInstances: [LoadedInstance]?
    public let isOmlxLoaded: Bool?
    public let loaded: Bool?
    public let state: String?
    public let status: String?
    
    public var settings: HomeAIModelSettings?
    public var modelAlias: String?
    
    // Optional extra OpenAI fields
    public let object: String?
    public let created: Int?
    public let ownedBy: String?
    public let modelType: String?
    public let quantization: String?
    
    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case format
        case architecture
        case sizeBytes = "size_bytes"
        case maxContextLength = "max_context_length"
        case maxModelLen = "max_model_len"
        case modelContextLength = "model_context_length"
        case loadedInstances = "loaded_instances"
        case isOmlxLoaded = "_isOmlxLoaded"
        case loaded
        case state
        case status
        case settings
        case modelAlias = "model_alias"
        case object, created
        case ownedBy = "owned_by"
        case modelType = "model_type"
        case quantization
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        self.format = try container.decodeIfPresent(String.self, forKey: .format)
        self.architecture = try container.decodeIfPresent(String.self, forKey: .architecture)
        self.sizeBytes = try container.decodeIfPresent(Int64.self, forKey: .sizeBytes)
        
        let decodedContext = try container.decodeIfPresent(Int.self, forKey: .maxContextLength)
            ?? container.decodeIfPresent(Int.self, forKey: .maxModelLen)
            ?? container.decodeIfPresent(Int.self, forKey: .modelContextLength)
        self.maxContextLength = decodedContext
        
        self.loadedInstances = try container.decodeIfPresent([LoadedInstance].self, forKey: .loadedInstances)
        self.isOmlxLoaded = try container.decodeIfPresent(Bool.self, forKey: .isOmlxLoaded)
        self.loaded = try container.decodeIfPresent(Bool.self, forKey: .loaded)
        self.state = try container.decodeIfPresent(String.self, forKey: .state)
        self.status = try container.decodeIfPresent(String.self, forKey: .status)
        self.settings = try container.decodeIfPresent(HomeAIModelSettings.self, forKey: .settings)
        self.modelAlias = try container.decodeIfPresent(String.self, forKey: .modelAlias)
        self.object = try container.decodeIfPresent(String.self, forKey: .object)
        self.created = try container.decodeIfPresent(Int.self, forKey: .created)
        self.ownedBy = try container.decodeIfPresent(String.self, forKey: .ownedBy)
        self.modelType = try container.decodeIfPresent(String.self, forKey: .modelType)
        self.quantization = try container.decodeIfPresent(String.self, forKey: .quantization)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(displayName, forKey: .displayName)
        try container.encodeIfPresent(format, forKey: .format)
        try container.encodeIfPresent(architecture, forKey: .architecture)
        try container.encodeIfPresent(sizeBytes, forKey: .sizeBytes)
        try container.encodeIfPresent(maxContextLength, forKey: .maxContextLength)
        try container.encodeIfPresent(loadedInstances, forKey: .loadedInstances)
        try container.encodeIfPresent(isOmlxLoaded, forKey: .isOmlxLoaded)
        try container.encodeIfPresent(loaded, forKey: .loaded)
        try container.encodeIfPresent(state, forKey: .state)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encodeIfPresent(settings, forKey: .settings)
        try container.encodeIfPresent(modelAlias, forKey: .modelAlias)
        try container.encodeIfPresent(object, forKey: .object)
        try container.encodeIfPresent(created, forKey: .created)
        try container.encodeIfPresent(ownedBy, forKey: .ownedBy)
        try container.encodeIfPresent(modelType, forKey: .modelType)
        try container.encodeIfPresent(quantization, forKey: .quantization)
    }
    
    public var isLoaded: Bool {
        if let explicitLoaded = loaded {
            return explicitLoaded
        }
        if let omlxLoaded = isOmlxLoaded {
            return omlxLoaded
        }
        if let instances = loadedInstances, !instances.isEmpty {
            return true
        }
        if let stateString = state {
            let lower = stateString.lowercased()
            if lower == "loaded" || lower == "active" || lower == "running" {
                return true
            }
        }
        if let statusString = status {
            let lower = statusString.lowercased()
            if lower == "loaded" || lower == "active" || lower == "running" {
                return true
            }
        }
        return false
    }
    
    public var effectiveDisplayName: String {
        if let alias = modelAlias, !alias.isEmpty {
            return alias
        }
        if let alias = settings?.modelAlias, !alias.isEmpty {
            return alias
        }
        if let disp = displayName, !disp.isEmpty {
            return disp
        }
        return id.components(separatedBy: "/").last ?? id
    }
    
    public init(
        id: String,
        displayName: String? = nil,
        format: String? = nil,
        architecture: String? = nil,
        sizeBytes: Int64? = nil,
        maxContextLength: Int? = nil,
        loadedInstances: [LoadedInstance]? = nil,
        isOmlxLoaded: Bool? = nil,
        loaded: Bool? = nil,
        state: String? = nil,
        status: String? = nil,
        settings: HomeAIModelSettings? = nil,
        modelAlias: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.format = format
        self.architecture = architecture
        self.sizeBytes = sizeBytes
        self.maxContextLength = maxContextLength
        self.loadedInstances = loadedInstances
        self.isOmlxLoaded = isOmlxLoaded
        self.loaded = loaded
        self.state = state
        self.status = status
        self.settings = settings
        self.modelAlias = modelAlias ?? settings?.modelAlias
        self.object = nil
        self.created = nil
        self.ownedBy = nil
        self.modelType = nil
        self.quantization = nil
    }
    
    public func withLoadedState(_ isLoaded: Bool) -> HomeAIModel {
        HomeAIModel(
            id: self.id,
            displayName: self.displayName,
            format: self.format,
            architecture: self.architecture,
            sizeBytes: self.sizeBytes,
            maxContextLength: self.maxContextLength,
            loadedInstances: isLoaded ? (self.loadedInstances ?? [LoadedInstance(id: self.id)]) : [],
            isOmlxLoaded: isLoaded,
            loaded: isLoaded,
            state: isLoaded ? "loaded" : "unloaded",
            status: isLoaded ? "loaded" : "unloaded",
            settings: self.settings,
            modelAlias: self.modelAlias
        )
    }
}

public struct HomeAIModelSettings: Codable, Hashable, Equatable {
    // Basic Settings
    public var modelAlias: String?
    public var modelTypeOverride: String?
    public var maxContextWindow: Int?
    public var maxTokens: Int?
    public var temperature: Double?
    public var topP: Double?
    public var topK: Int?
    public var minP: Double?
    public var repetitionPenalty: Double?
    public var presencePenalty: Double?
    public var ttlSeconds: Int?
    
    // Advanced Settings
    public var enableThinking: Bool?
    public var thinkingBudgetEnabled: Bool?
    public var thinkingBudgetTokens: Int?
    public var mtpEnabled: Bool?
    public var mtpAdaptiveMaxDepth: Int?
    public var turboquantKvEnabled: Bool?
    public var turboquantKvBits: Double?
    public var dflashEnabled: Bool?
    public var qwen35AnePrefillEnabled: Bool?
    public var forceSampling: Bool?
    public var maxToolResultTokens: Int?
    public var isPinned: Bool?
    public var isFavorite: Bool?
    public var activeProfileName: String?
    
    enum CodingKeys: String, CodingKey {
        case modelAlias = "model_alias"
        case modelTypeOverride = "model_type_override"
        case maxContextWindow = "max_context_window"
        case maxTokens = "max_tokens"
        case temperature
        case topP = "top_p"
        case topK = "top_k"
        case minP = "min_p"
        case repetitionPenalty = "repetition_penalty"
        case presencePenalty = "presence_penalty"
        case ttlSeconds = "ttl_seconds"
        
        case enableThinking = "enable_thinking"
        case thinkingBudgetEnabled = "thinking_budget_enabled"
        case thinkingBudgetTokens = "thinking_budget_tokens"
        case mtpEnabled = "mtp_enabled"
        case mtpAdaptiveMaxDepth = "mtp_adaptive_max_depth"
        case turboquantKvEnabled = "turboquant_kv_enabled"
        case turboquantKvBits = "turboquant_kv_bits"
        case dflashEnabled = "dflash_enabled"
        case qwen35AnePrefillEnabled = "qwen35_ane_prefill_enabled"
        case forceSampling = "force_sampling"
        case maxToolResultTokens = "max_tool_result_tokens"
        case isPinned = "is_pinned"
        case isFavorite = "is_favorite"
        case activeProfileName = "active_profile_name"
    }
    
    public init(
        modelAlias: String? = nil,
        modelTypeOverride: String? = nil,
        maxContextWindow: Int? = nil,
        maxTokens: Int? = nil,
        temperature: Double? = nil,
        topP: Double? = nil,
        topK: Int? = nil,
        minP: Double? = nil,
        repetitionPenalty: Double? = nil,
        presencePenalty: Double? = nil,
        ttlSeconds: Int? = nil,
        enableThinking: Bool? = nil,
        thinkingBudgetEnabled: Bool? = nil,
        thinkingBudgetTokens: Int? = nil,
        mtpEnabled: Bool? = nil,
        mtpAdaptiveMaxDepth: Int? = nil,
        turboquantKvEnabled: Bool? = nil,
        turboquantKvBits: Double? = nil,
        dflashEnabled: Bool? = nil,
        qwen35AnePrefillEnabled: Bool? = nil,
        forceSampling: Bool? = nil,
        maxToolResultTokens: Int? = nil,
        isPinned: Bool? = nil,
        isFavorite: Bool? = nil,
        activeProfileName: String? = nil
    ) {
        self.modelAlias = modelAlias
        self.modelTypeOverride = modelTypeOverride
        self.maxContextWindow = maxContextWindow
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.topP = topP
        self.topK = topK
        self.minP = minP
        self.repetitionPenalty = repetitionPenalty
        self.presencePenalty = presencePenalty
        self.ttlSeconds = ttlSeconds
        self.enableThinking = enableThinking
        self.thinkingBudgetEnabled = thinkingBudgetEnabled
        self.thinkingBudgetTokens = thinkingBudgetTokens
        self.mtpEnabled = mtpEnabled
        self.mtpAdaptiveMaxDepth = mtpAdaptiveMaxDepth
        self.turboquantKvEnabled = turboquantKvEnabled
        self.turboquantKvBits = turboquantKvBits
        self.dflashEnabled = dflashEnabled
        self.qwen35AnePrefillEnabled = qwen35AnePrefillEnabled
        self.forceSampling = forceSampling
        self.maxToolResultTokens = maxToolResultTokens
        self.isPinned = isPinned
        self.isFavorite = isFavorite
        self.activeProfileName = activeProfileName
    }
    
    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [:]
        if let modelAlias = modelAlias { dict["model_alias"] = modelAlias }
        if let modelTypeOverride = modelTypeOverride { dict["model_type_override"] = modelTypeOverride }
        if let maxContextWindow = maxContextWindow { dict["max_context_window"] = maxContextWindow }
        if let maxTokens = maxTokens { dict["max_tokens"] = maxTokens }
        if let temperature = temperature { dict["temperature"] = temperature }
        if let topP = topP { dict["top_p"] = topP }
        if let topK = topK { dict["top_k"] = topK }
        if let minP = minP { dict["min_p"] = minP }
        if let repetitionPenalty = repetitionPenalty { dict["repetition_penalty"] = repetitionPenalty }
        if let presencePenalty = presencePenalty { dict["presence_penalty"] = presencePenalty }
        if let ttlSeconds = ttlSeconds { dict["ttl_seconds"] = ttlSeconds }
        
        if let enableThinking = enableThinking { dict["enable_thinking"] = enableThinking }
        if let thinkingBudgetEnabled = thinkingBudgetEnabled { dict["thinking_budget_enabled"] = thinkingBudgetEnabled }
        if let thinkingBudgetTokens = thinkingBudgetTokens { dict["thinking_budget_tokens"] = thinkingBudgetTokens }
        if let mtpEnabled = mtpEnabled { dict["mtp_enabled"] = mtpEnabled }
        if let mtpAdaptiveMaxDepth = mtpAdaptiveMaxDepth { dict["mtp_adaptive_max_depth"] = mtpAdaptiveMaxDepth }
        if let turboquantKvEnabled = turboquantKvEnabled { dict["turboquant_kv_enabled"] = turboquantKvEnabled }
        if let turboquantKvBits = turboquantKvBits { dict["turboquant_kv_bits"] = turboquantKvBits }
        if let dflashEnabled = dflashEnabled { dict["dflash_enabled"] = dflashEnabled }
        if let qwen35AnePrefillEnabled = qwen35AnePrefillEnabled { dict["qwen35_ane_prefill_enabled"] = qwen35AnePrefillEnabled }
        
        if let forceSampling = forceSampling { dict["force_sampling"] = forceSampling }
        if let maxToolResultTokens = maxToolResultTokens { dict["max_tool_result_tokens"] = maxToolResultTokens }
        if let isPinned = isPinned { dict["is_pinned"] = isPinned }
        if let isFavorite = isFavorite { dict["is_favorite"] = isFavorite }
        if let activeProfileName = activeProfileName { dict["active_profile_name"] = activeProfileName }
        
        return dict
    }
}

public struct OMLXProfile: Identifiable, Codable, Hashable {
    public var id: String { name }
    public let name: String
    public let displayName: String?
    public let description: String?
    public let settings: HomeAIModelSettings?
    public let createdAt: String?
    public let updatedAt: String?
    public let isDefault: Bool?
    
    enum CodingKeys: String, CodingKey {
        case name
        case displayName = "display_name"
        case description
        case settings
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case isDefault = "is_default"
    }
    
    public init(
        name: String,
        displayName: String? = nil,
        description: String? = nil,
        settings: HomeAIModelSettings? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil,
        isDefault: Bool? = nil
    ) {
        self.name = name
        self.displayName = displayName
        self.description = description
        self.settings = settings
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isDefault = isDefault
    }
}

public struct OMLXProfilesResponse: Codable {
    public let profiles: [OMLXProfile]?
}

public struct OMLXUpdateSettingsResponse: Codable {
    public let success: Bool?
    public let modelId: String?
    public let status: String?
    public let settings: HomeAIModelSettings?
    public let requiresReload: Bool?
    
    enum CodingKeys: String, CodingKey {
        case success
        case modelId = "model_id"
        case status
        case settings
        case requiresReload = "requires_reload"
    }
}

public struct HomeAIModelsResponse: Codable {
    public let object: String?
    public let data: [HomeAIModel]?
    public let models: [HomeAIModel]?
    
    public var modelList: [HomeAIModel] {
        models ?? data ?? []
    }
}

public struct ToolCallDelta: Codable, Equatable {
    public let index: Int?
    public let id: String?
    public let type: String?
    public let function: FunctionDelta?
    
    public init(index: Int? = nil, id: String? = nil, type: String? = nil, function: FunctionDelta? = nil) {
        self.index = index
        self.id = id
        self.type = type
        self.function = function
    }
}

public struct FunctionDelta: Codable, Equatable {
    public let name: String?
    public let arguments: String?
    
    public init(name: String? = nil, arguments: String? = nil) {
        self.name = name
        self.arguments = arguments
    }
}

public struct CompletionUsage: Codable, Equatable {
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalTokens: Int
    
    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
    }
    
    public init(promptTokens: Int = 0, completionTokens: Int = 0, totalTokens: Int = 0) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.promptTokens = try container.decodeIfPresent(Int.self, forKey: .promptTokens) ?? 0
        self.completionTokens = try container.decodeIfPresent(Int.self, forKey: .completionTokens) ?? 0
        let decodedTotal = try container.decodeIfPresent(Int.self, forKey: .totalTokens)
        self.totalTokens = decodedTotal ?? (self.promptTokens + self.completionTokens)
    }
}

public struct ChatCompletionChunk: Codable {
    public struct Choice: Codable {
        public struct Delta: Codable {
            public let role: String?
            public let content: String?
            public let toolCalls: [ToolCallDelta]?
            
            enum CodingKeys: String, CodingKey {
                case role, content
                case toolCalls = "tool_calls"
            }
            
            public init(role: String? = nil, content: String? = nil, toolCalls: [ToolCallDelta]? = nil) {
                self.role = role
                self.content = content
                self.toolCalls = toolCalls
            }
        }
        public let delta: Delta
        public let finishReason: String?
        
        enum CodingKeys: String, CodingKey {
            case delta
            case finishReason = "finish_reason"
        }
        
        public init(delta: Delta, finishReason: String? = nil) {
            self.delta = delta
            self.finishReason = finishReason
        }
    }
    public let id: String?
    public let choices: [Choice]
    public let usage: CompletionUsage?
    
    enum CodingKeys: String, CodingKey {
        case id, choices, usage
    }
    
    public init(id: String? = nil, choices: [Choice], usage: CompletionUsage? = nil) {
        self.id = id
        self.choices = choices
        self.usage = usage
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id)
        self.choices = try container.decodeIfPresent([Choice].self, forKey: .choices) ?? []
        self.usage = try container.decodeIfPresent(CompletionUsage.self, forKey: .usage)
    }
}
