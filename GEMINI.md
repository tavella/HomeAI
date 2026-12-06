# GEMINI.md — HomeAI Project Context

## Project Overview

**HomeAI** is a native, privacy-first iOS and iPadOS client for local and private-network LLM inference servers, specifically targeting **oMLX** and **OpenAI-compatible** backends over local LAN or Tailscale mesh VPNs.

- **Language & UI:** Swift, SwiftUI, adaptive `NavigationSplitView`, custom Liquid Glass styling (`LiquidGlass.swift`), and theme support (`system`, `dark`, `light`, `warm_navy`).
- **Target Platform:** iOS / iPadOS 17.0+ (Xcode 16.0+).
- **Dependencies:** Zero third-party packages — built exclusively on Apple system frameworks (`SwiftUI`, `SwiftData`, `Combine`, `Security`, `CloudKit`, `PDFKit`, `PhotosUI`, `UniformTypeIdentifiers`, `os`).
- **Persistence & Sync:** `SwiftData` backed by the app's private CloudKit container with automatic three-tier initialization fallback:
  1. Persistent SQLite + private CloudKit sync
  2. Local-only persistent SQLite (`cloudKitDatabase: .none`)
  3. Ephemeral in-memory `ModelContainer`

### Directory Structure

```text
HomeAI/
├── App/          # Entry point (HomeAIApp.swift), AppDelegate, Info.plist, entitlements, PrivacyInfo.xcprivacy
├── Models/       # SwiftData @Model schemas (Conversation, ChatMessage, MessageAttachment, HostPreset) & API Codables
├── Services/     # Networking (HomeAIClient, SSEParser), ConnectionManager, KeychainManager, CloudKitSyncMonitor,
│                 # WebSearchService, ConversationSearchService, BackgroundTaskManager, AppLogger, media/export helpers
├── ViewModels/   # @MainActor ObservableObject coordinators (ChatViewModel, SettingsViewModel, etc.)
└── Views/        # SwiftUI views organized into MainView.swift, Sidebar/, Chat/, Settings/, Components/, Utilities/
HomeAITests/      # XCTest unit and integration test suites (networking, SSE, SwiftData/CloudKit, search, security, UI)
HomeAI.xcodeproj/ # Xcode project and shared HomeAI scheme
```

---

## Building, Running, and Testing

### Build (CLI)

```bash
xcodebuild build -project HomeAI.xcodeproj -scheme HomeAI -destination "generic/platform=iOS Simulator" -quiet
```

### Run Full Test Suite

```bash
xcodebuild test -project HomeAI.xcodeproj -scheme HomeAI -destination "platform=iOS Simulator,name=iPhone 17"
```

> **Tip:** If `iPhone 17` is not installed locally, list available simulators with `xcrun simctl list devices available` and substitute an installed iPhone simulator name or UDID.

### Run a Single Test Class or Test Case

```bash
# Single test class
xcodebuild test -project HomeAI.xcodeproj -scheme HomeAI -destination "platform=iOS Simulator,name=iPhone 17" -only-testing:HomeAITests/HomeAIClientTests

# Single test method
xcodebuild test -project HomeAI.xcodeproj -scheme HomeAI -destination "platform=iOS Simulator,name=iPhone 17" -only-testing:HomeAITests/ChatViewModelTests/testAttachMultipleImagesUpToLimit
```

---

## Architecture & Development Conventions

### 1. Concurrency & Lifecycle
- **MainActor Isolation:** ViewModels (`ChatViewModel`, `SettingsViewModel`, `ModelSettingsViewModel`, `ConversationSearchViewModel`), `ConnectionManager`, and `HomeAIClient` are `@MainActor`-isolated. Mark pure static utilities and shared `URLSession` instances as `nonisolated` where appropriate.
- **Cancellation & Backgrounding:** Network calls and SSE token streams must check `try Task.checkCancellation()` and cooperate with `BackgroundTaskManager` so active generations either renew background execution time or gracefully stop and persist partial output upon expiration.

### 2. SwiftData & CloudKit Schema Rules
- **CloudKit Compatibility:** All `@Model` classes (`Conversation`, `ChatMessage`, `MessageAttachment`, `HostPreset`) sync with CloudKit. Every stored property must have a default value or be optional, relationships must be optional (e.g., `messages: [ChatMessage]? = []`), and `@Attribute(.unique)` must **not** be used.
- **Soft Deletion:** Deleting a conversation sets `isTrashed = true` and `trashedAt = Date()` so deletions sync across devices via CloudKit; `HomeAIApp.purgeExpiredTrashedChats(modelContext:)` permanently deletes trashed conversations older than 30 days.
- **Message Ordering:** Always append messages via `conversation.addMessage(_:)` and read ordered history via `conversation.sortedMessages`, which uses `(timestamp, sequenceIndex)` as a deterministic tie-breaker.
- **Naming Alias:** `public typealias ChatSession = Conversation` exists in `Conversation.swift` for backwards compatibility across views and tests. Prefer `Conversation` in new code while keeping `ChatSession` functional.

### 3. Networking & Multimodal Payloads
- **Endpoints:** `ConnectionManager.baseURL` normalizes host/port inputs into `http(s)://<host>:<port>/v1`. `HomeAIClient` communicates with standard OpenAI `/v1/models` and `/v1/chat/completions` (SSE streaming via `SSEParser`) alongside oMLX `/admin/api/*` endpoints for model loading, unloading, aliases, and per-model settings.
- **Attachments:** Images are downsampled (`<=1568px`) and JPEG-compressed via `ImageProcessingHelper` (capped at `ChatViewModel.maxImageAttachments = 5` per message). Document attachments (PDF, plain text, Markdown) are capped at 50 MB and injected as extracted text in `Conversation.buildPayloads(limit:)`.

### 4. Security, Privacy & Logging
- **Unified Logging:** Always log via `AppLogger` (`network`, `security`, `storage`, `export`, `chat`, `settings`) backed by `os.Logger`. Annotate URLs, hostnames, errors with user context, or potentially sensitive values with `privacy: .private`. Never use `print()` in production code or log raw API keys/prompts.
- **Credentials:** Store and retrieve API keys exclusively through `KeychainManager` — never in `@AppStorage` or `UserDefaults`.
- **Network Hygiene:** `HomeAIClient` sessions set `connectionProxyDictionary = [:]` and validate `http`/`https` schemes. Private subnet and Tailscale CGNAT (`100.64.0.0/10`) checks live in `ConnectionManager.isPrivateOrLocalAddress(_:)`.

### 5. Testing Conventions
- **Framework:** Tests use `XCTest` with `@MainActor final class <Name>Tests: XCTestCase` and `@testable import HomeAI`.
- **Network Mocking:** Inject an ephemeral `URLSession` registered with `MockURLProtocol` into `HomeAIClient(baseURL:apiKey:session:)` — unit tests must never make live network requests.
- **Persistence Isolation:** Instantiate an in-memory `ModelContainer` (`ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)`) in `setUpWithError()` and clean up mutated singleton state (such as `ConnectionManager.shared` properties or `MockURLProtocol.requestHandler`) in `tearDown()` / `tearDownWithError()`.

### 6. Xcode Project & Git Hygiene
- When creating, moving, or deleting Swift source or test files, ensure `HomeAI.xcodeproj` target membership stays synchronized (prefer Xcode MCP file tools when available rather than hand-editing `project.pbxproj`).
- `scripts/`, `.env*`, and `*.local` files are git-ignored for local development utilities and environment configuration; never commit secrets or local host credentials.
