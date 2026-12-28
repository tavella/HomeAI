import XCTest
import SwiftData
import SwiftUI
@testable import HomeAI

@MainActor
final class FormattingAndLayoutTests: XCTestCase {
    var container: ModelContainer!
    var context: ModelContext!
    
    override func setUpWithError() throws {
        let schema = Schema([
            ChatSession.self,
            ChatMessage.self,
            MessageAttachment.self,
            HostPreset.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [config])
        context = ModelContext(container)
    }
    
    override func tearDownWithError() throws {
        container = nil
        context = nil
    }
    
    func testHostPresetPortFormattingHasNoComma() {
        let preset = HostPreset(name: "Test Server", hostname: "100.64.0.1", port: 1234)
        let formattedString = "\(preset.hostname):\(String(preset.port))"
        XCTAssertEqual(formattedString, "100.64.0.1:1234")
        XCTAssertFalse(formattedString.contains(","))
        
        let highPortPreset = HostPreset(name: "High Port", hostname: "localhost", port: 11434)
        let highPortString = "\(highPortPreset.hostname):\(String(highPortPreset.port))"
        XCTAssertEqual(highPortString, "localhost:11434")
        XCTAssertFalse(highPortString.contains(","))
    }
    
    func testMarkdownContentViewCreation() {
        let markdownText = """
        # Title
        Here is some **bold** and *italic* text.
        ```swift
        let x = 42
        print(x)
        ```
        And a list:
        - Item 1
        - Item 2
        """
        let view = MarkdownContentView(content: markdownText, isUser: false)
        XCTAssertNotNil(view)
        
        let userView = MarkdownContentView(content: "User message", isUser: true)
        XCTAssertNotNil(userView)
    }
    
    func testMarkdownBlockParsingHeadings() {
        let markdown = """
        # Heading 1
        ## Heading 2
        ### Heading 3
        #### Heading 4
        """
        let blocks = MarkdownContentView.parseBlocks(markdown)
        XCTAssertEqual(blocks.count, 4)
        
        if case .heading(let level, let text) = blocks[0] {
            XCTAssertEqual(level, 1)
            XCTAssertEqual(text, "Heading 1")
        } else {
            XCTFail("Expected heading block at index 0")
        }
        
        if case .heading(let level, let text) = blocks[1] {
            XCTAssertEqual(level, 2)
            XCTAssertEqual(text, "Heading 2")
        } else {
            XCTFail("Expected heading block at index 1")
        }
        
        if case .heading(let level, let text) = blocks[2] {
            XCTAssertEqual(level, 3)
            XCTAssertEqual(text, "Heading 3")
        } else {
            XCTFail("Expected heading block at index 2")
        }
        
        if case .heading(let level, let text) = blocks[3] {
            XCTAssertEqual(level, 4)
            XCTAssertEqual(text, "Heading 4")
        } else {
            XCTFail("Expected heading block at index 3")
        }
    }
    
    func testMarkdownBlockParsingLists() {
        let bulletMarkdown = """
        - Bullet Item 1
        - Bullet Item 2
          - Nested Bullet Item
        """
        let bulletBlocks = MarkdownContentView.parseBlocks(bulletMarkdown)
        XCTAssertEqual(bulletBlocks.count, 1)
        if case .bulletList(let items) = bulletBlocks[0] {
            XCTAssertEqual(items.count, 3)
            XCTAssertEqual(items[0].text, "Bullet Item 1")
            XCTAssertEqual(items[0].indentLevel, 0)
            XCTAssertEqual(items[2].text, "Nested Bullet Item")
            XCTAssertEqual(items[2].indentLevel, 1)
        } else {
            XCTFail("Expected bulletList block")
        }
        
        let numberedMarkdown = """
        1. First step
        2. Second step
        3. Third step
        """
        let numberedBlocks = MarkdownContentView.parseBlocks(numberedMarkdown)
        XCTAssertEqual(numberedBlocks.count, 1)
        if case .numberedList(let items) = numberedBlocks[0] {
            XCTAssertEqual(items.count, 3)
            XCTAssertEqual(items[0].text, "First step")
            XCTAssertEqual(items[0].number, 1)
            XCTAssertEqual(items[1].number, 2)
            XCTAssertEqual(items[2].number, 3)
        } else {
            XCTFail("Expected numberedList block")
        }
    }
    
    func testMarkdownBlockParsingTaskLists() {
        let taskMarkdown = """
        - [ ] Todo item
        - [x] Done item
        - [X] Also done
        - Plain bullet
        """
        let blocks = MarkdownContentView.parseBlocks(taskMarkdown)
        XCTAssertEqual(blocks.count, 1)
        if case .bulletList(let items) = blocks[0] {
            XCTAssertEqual(items.count, 4)
            XCTAssertEqual(items[0].checked, false)
            XCTAssertEqual(items[0].text, "Todo item")
            XCTAssertEqual(items[1].checked, true)
            XCTAssertEqual(items[1].text, "Done item")
            XCTAssertEqual(items[2].checked, true)
            XCTAssertEqual(items[2].text, "Also done")
            XCTAssertNil(items[3].checked)
            XCTAssertEqual(items[3].text, "Plain bullet")
        } else {
            XCTFail("Expected bulletList block")
        }
    }

    private func plainText(of attributed: AttributedString) -> String {
        var result = ""
        for scalar in attributed.unicodeScalars { result.append(Character(scalar)) }
        return result
    }

    func testInlineStrikethroughParsing() {
        guard let attributed = MarkdownContentView.parseInlineAttributed("Keep ~~struck~~ and **bold** text") else {
            XCTFail("Expected parsed attributed string")
            return
        }
        XCTAssertEqual(plainText(of: attributed), "Keep struck and bold text")
        let struckRuns = attributed.runs.filter { $0.strikethroughStyle == .single }
        XCTAssertEqual(struckRuns.count, 1, "Only the ~~ segment should be struck through")

        // Unmatched marker stays literal and unstruck.
        guard let unmatched = MarkdownContentView.parseInlineAttributed("Literal ~~ marker") else {
            XCTFail("Expected parsed attributed string")
            return
        }
        XCTAssertEqual(plainText(of: unmatched), "Literal ~~ marker")
        XCTAssertTrue(unmatched.runs.allSatisfy { $0.strikethroughStyle == nil })
    }

    func testMarkdownBlockParsingTable() {
        let tableMarkdown = """
        | Language | Typing | Speed |
        |---|---|---|
        | Swift | Static | Fast |
        | Python | Dynamic | Medium |
        """
        let blocks = MarkdownContentView.parseBlocks(tableMarkdown)
        XCTAssertEqual(blocks.count, 1)
        if case .table(let headers, let rows) = blocks[0] {
            XCTAssertEqual(headers, ["Language", "Typing", "Speed"])
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(rows[0], ["Swift", "Static", "Fast"])
            XCTAssertEqual(rows[1], ["Python", "Dynamic", "Medium"])
        } else {
            XCTFail("Expected table block")
        }
    }
    
    func testMarkdownBlockParsingBlockquoteAndDivider() {
        let markdown = """
        > This is a blockquote note.
        > Continued note.
        
        ---
        
        Regular paragraph text.
        """
        let blocks = MarkdownContentView.parseBlocks(markdown)
        XCTAssertEqual(blocks.count, 3)
        
        if case .blockquote(let text) = blocks[0] {
            XCTAssertTrue(text.contains("This is a blockquote note."))
            XCTAssertTrue(text.contains("Continued note."))
        } else {
            XCTFail("Expected blockquote block at index 0")
        }
        
        if case .divider = blocks[1] {
            // Success
        } else {
            XCTFail("Expected divider block at index 1")
        }
        
        if case .paragraph(let text) = blocks[2] {
            XCTAssertEqual(text, "Regular paragraph text.")
        } else {
            XCTFail("Expected paragraph block at index 2")
        }
    }
    
    func testMarkdownBlockParsingCodeBlocksAndStreaming() {
        let completedCodeMarkdown = """
        Explanation before code:
        ```python
        def greet():
            print("Hello")
        ```
        Explanation after code.
        """
        let blocks = MarkdownContentView.parseBlocks(completedCodeMarkdown)
        XCTAssertEqual(blocks.count, 3)
        if case .codeBlock(let lang, let code) = blocks[1] {
            XCTAssertEqual(lang, "python")
            XCTAssertTrue(code.contains("def greet():"))
        } else {
            XCTFail("Expected codeBlock at index 1")
        }
        
        // Streaming unclosed code block
        let streamingCodeMarkdown = """
        ```swift
        let streaming = true
        """
        let streamingBlocks = MarkdownContentView.parseBlocks(streamingCodeMarkdown)
        XCTAssertFalse(streamingBlocks.isEmpty)
        if case .codeBlock(let lang, let code) = streamingBlocks[0] {
            XCTAssertEqual(lang, "swift")
            XCTAssertEqual(code, "let streaming = true")
        } else {
            XCTFail("Expected codeBlock for unclosed streaming markdown")
        }
    }
    
    func testStatusBadgeViewCreation() {
        let connectedBadge = StatusBadgeView(isConnected: true, isTesting: false)
        XCTAssertNotNil(connectedBadge)
        
        let testingBadge = StatusBadgeView(isConnected: false, isTesting: true)
        XCTAssertNotNil(testingBadge)
        
        let disconnectedBadge = StatusBadgeView(isConnected: false, isTesting: false)
        XCTAssertNotNil(disconnectedBadge)
    }
    
    func testMessageBubbleDynamicThinkingView() {
        let msg = ChatMessage(role: .assistant, content: "", isStreaming: true)
        let bubbleLocal = MessageBubbleView(
            message: msg,
            modelName: "Qwen 2.5",
            isSearchingWeb: false,
            webSearchStatus: nil,
            onTapAttachment: { _ in }
        )
        XCTAssertNotNil(bubbleLocal)
        
        let bubbleWeb = MessageBubbleView(
            message: msg,
            modelName: "Qwen 2.5",
            isSearchingWeb: true,
            webSearchStatus: "Searching web for local weather...",
            onTapAttachment: { _ in }
        )
        XCTAssertNotNil(bubbleWeb)
    }
    
    func testMarkdownContentViewLeadingNewlinesAndThinkingTagsAreSanitized() {
        let textWithLeadingNewlines = "\n\n\n\nI can't reliably state the exact current temperature..."
        let view1 = MarkdownContentView(content: textWithLeadingNewlines, isUser: false)
        XCTAssertNotNil(view1)
        
        let textWithThinkingTags = "<think>\nThinking about the user's weather question...\n</think>\n\nHere is the answer."
        let view2 = MarkdownContentView(content: textWithThinkingTags, isUser: false)
        XCTAssertNotNil(view2)
        
        let blocks = MarkdownContentView.parseBlocks(textWithThinkingTags)
        XCTAssertEqual(blocks.count, 1)
        if case .paragraph(let text) = blocks[0] {
            XCTAssertEqual(text, "Here is the answer.")
        } else {
            XCTFail("Expected sanitized paragraph block")
        }
    }
    
    func testMarkdownLongContentAndListParsing() {
        let sampleMarkdown = """
        **Setup Requirements**
        1. Local inference server must expose a reachable API
          - It should listen on an address accessible over the network (e.g. 192.168.1.100)
          - If it only listens on localhost, configure:
            - a bind to 0.0.0.0, or
            - an SSH tunnel, or
            - Tailscale / WireGuard
        2. Client application must support custom model endpoints
          - If it supports OpenAI-compatible endpoints, configure the baseURL directly.
          - If custom headers are required, set:
            - an authentication Bearer token, or
            - custom model parameters in settings
        """
        
        let blocks = MarkdownContentView.parseBlocks(sampleMarkdown)
        XCTAssertGreaterThanOrEqual(blocks.count, 4)
        
        let view = MarkdownContentView(content: sampleMarkdown, isUser: false)
        XCTAssertNotNil(view)
    }
    func testMessageBubbleResponseActionButtonsAndCopying() {
        let responseContent = "This is a detailed response from the local AI model explaining quantum computing."
        let assistantMessage = ChatMessage(role: .assistant, content: responseContent)
        context.insert(assistantMessage)
        try? context.save()
        
        let bubbleView = MessageBubbleView(
            message: assistantMessage,
            modelName: "qwen-2.5-7b-instruct",
            onTapAttachment: { _ in }
        )
        XCTAssertNotNil(bubbleView)
        XCTAssertEqual(bubbleView.message.content, responseContent)
        XCTAssertFalse(bubbleView.message.isStreaming)
        XCTAssertEqual(bubbleView.message.role, .assistant)
        
        // Test copying response content directly to UIPasteboard
        UIPasteboard.general.string = ""
        bubbleView.copyContent()
        XCTAssertEqual(UIPasteboard.general.string, responseContent, "copyContent() must copy the complete response text to the system pasteboard")
    }
    
    func testMessageBubbleUserMessageCopying() {
        let userPrompt = "What is the capital of France?"
        let userMessage = ChatMessage(role: .user, content: userPrompt)
        context.insert(userMessage)
        try? context.save()
        
        let userBubbleView = MessageBubbleView(
            message: userMessage,
            modelName: "User",
            onTapAttachment: { _ in }
        )
        XCTAssertNotNil(userBubbleView)
        
        UIPasteboard.general.string = ""
        userBubbleView.copyContent()
        XCTAssertEqual(UIPasteboard.general.string, userPrompt, "copyContent() on user message must copy the user prompt")
    }
    
    func testShareSheetProtectsAgainstEmptyItemsModal() {
        // Test with empty activity items: must provide fallback to prevent modal with only app icon and close X
        let emptyShareSheet = ShareSheet(activityItems: [])
        XCTAssertEqual(emptyShareSheet.effectiveActivityItems.count, 1)
        XCTAssertEqual(emptyShareSheet.effectiveActivityItems.first as? String, "HomeAI Content")
        
        // Test with populated content
        let populatedShareSheet = ShareSheet(activityItems: ["Shared AI response content"])
        XCTAssertEqual(populatedShareSheet.effectiveActivityItems.count, 1)
        XCTAssertEqual(populatedShareSheet.effectiveActivityItems.first as? String, "Shared AI response content")
    }
    
    func testThemeBackgroundColorsForWindowCanvas() {
        ConnectionManager.shared.applyTheme("warm_navy")
        let warmNavyColor = UIColor.themeBackground
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        warmNavyColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        XCTAssertEqual(Int(round(red * 255)), 13)
        XCTAssertEqual(Int(round(green * 255)), 20)
        XCTAssertEqual(Int(round(blue * 255)), 36)
        
        ConnectionManager.shared.applyTheme("dark")
        let darkColor = UIColor.themeBackground
        darkColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        XCTAssertEqual(Int(round(red * 255)), 18)
        XCTAssertEqual(Int(round(green * 255)), 18)
        XCTAssertEqual(Int(round(blue * 255)), 20)
        
        ConnectionManager.shared.applyTheme("light")
        let lightColor = UIColor.themeBackground
        lightColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        XCTAssertEqual(Int(round(red * 255)), 246)
        XCTAssertEqual(Int(round(green * 255)), 247)
        XCTAssertEqual(Int(round(blue * 255)), 251)
    }
    
    func testChatDetailViewHeaderStructure() {
        let session = ChatSession(title: "Header Test Conversation", selectedModel: "test-model")
        let detailView = ChatDetailView(session: session)
        XCTAssertNotNil(detailView)
        XCTAssertEqual(detailView.session.title, "Header Test Conversation")
    }
    
    func testUnfoldedDuoLayoutAndInspectorComponents() {
        let session = ChatSession(
            title: "iPhone Duo Unfolded Test",
            systemPrompt: "You are an assistant optimized for foldable displays.",
            selectedModel: "mlx-community/Qwen2.5-7B-Instruct-4bit",
            systemPromptTitle: "Duo Assistant"
        )
        let msg1 = ChatMessage(role: .user, content: "Testing unfolded portrait and landscape", tokenCount: 12)
        let msg2 = ChatMessage(role: .assistant, content: "Rendering multi-column layout and inspector pane.", tokenCount: 28)
        session.messages = [msg1, msg2]
        context.insert(session)
        try? context.save()
        
        // Test unfolded landscape configuration
        var sidebarToggled = false
        var newChatTriggered = false
        var settingsOpened = false
        let landscapeDetail = ChatDetailView(
            session: session,
            onToggleSidebar: { sidebarToggled = true },
            onNewChat: { newChatTriggered = true },
            onOpenSettings: { settingsOpened = true },
            isSidebarCollapsed: false,
            isLandscape: true,
            showingInspector: .constant(true)
        )
        XCTAssertNotNil(landscapeDetail)
        XCTAssertTrue(landscapeDetail.isLandscapeOrientation)
        if DuoDeviceHelper.isDuoDevice {
            // On iPhone Duo in landscape, the show/hide left bar button is moved to the far right bar
            XCTAssertFalse(landscapeDetail.showsSidebarToggle)
        } else {
            XCTAssertTrue(landscapeDetail.showsSidebarToggle)
        }
        landscapeDetail.onToggleSidebar?()
        landscapeDetail.onNewChat?()
        landscapeDetail.onOpenSettings?()
        XCTAssertTrue(sidebarToggled)
        XCTAssertTrue(newChatTriggered)
        XCTAssertTrue(settingsOpened)
        
        // Test unfolded portrait configuration
        let portraitDetail = ChatDetailView(
            session: session,
            onToggleSidebar: {},
            onNewChat: {},
            onOpenSettings: {},
            isSidebarCollapsed: true,
            isLandscape: false,
            showingInspector: .constant(true)
        )
        XCTAssertNotNil(portraitDetail)
        XCTAssertFalse(portraitDetail.isLandscapeOrientation)
        XCTAssertTrue(portraitDetail.showsSidebarToggle)
        
        // Test ChatInspectorView
        var modelSwitched = false
        var promptSwitched = false
        var renamed = false
        var closedInspector = false
        let inspector = ChatInspectorView(
            session: session,
            onSwitchModel: { modelSwitched = true },
            onSwitchPrompt: { promptSwitched = true },
            onRename: { renamed = true },
            onNewChat: {},
            onOpenSettings: {},
            onClose: { closedInspector = true }
        )
        XCTAssertNotNil(inspector)
        inspector.onSwitchModel()
        inspector.onSwitchPrompt()
        inspector.onRename()
        inspector.onClose?()
        XCTAssertTrue(modelSwitched)
        XCTAssertTrue(promptSwitched)
        XCTAssertTrue(renamed)
        XCTAssertTrue(closedInspector)
        
        // Test AdaptiveVerticalBarModifier & MainView & PrivacyShieldView
        let verticalBarModifier = AdaptiveVerticalBarModifier(
            onToggleSidebar: {},
            onNewChat: {},
            onSwitchModel: {},
            onOpenSettings: {},
            onToggleInspector: {},
            isInspectorVisible: true,
            isSidebarCollapsed: false,
            isRegularWidth: true
        )
        XCTAssertNotNil(verticalBarModifier)
        XCTAssertTrue(verticalBarModifier.isInspectorVisible)
        XCTAssertFalse(verticalBarModifier.isSidebarCollapsed)
        XCTAssertTrue(verticalBarModifier.isRegularWidth)
        
        let mainView = MainView()
        XCTAssertNotNil(mainView)
        
        let shieldView = PrivacyShieldView()
        XCTAssertNotNil(shieldView)
    }
    
    func testMarkdownBlockParsingDeterministicIdentifiersAndStreamingInit() {
        let markdown = """
        - Repeat item
        - Repeat item
        
        ---
        
        1. First step
        2. Second step
        """
        
        let firstParse = MarkdownContentView.parseBlocks(markdown)
        let secondParse = MarkdownContentView.parseBlocks(markdown)
        
        XCTAssertEqual(firstParse, secondParse)
        XCTAssertEqual(firstParse.map(\.id), secondParse.map(\.id))
        
        if case .bulletList(let items) = firstParse.first {
            XCTAssertEqual(items.count, 2)
            XCTAssertNotEqual(items[0].id, items[1].id)
        } else {
            XCTFail("Expected bulletList as first block")
        }
        
        let streamingView = MarkdownContentView(content: markdown, isUser: false, isStreaming: true)
        XCTAssertTrue(streamingView.isStreaming)
    }
}
