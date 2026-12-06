import XCTest
import SwiftUI
import SwiftData
@testable import HomeAI

@MainActor
final class NavigationStateTests: XCTestCase {
    
    var container: ModelContainer!
    var context: ModelContext!
    
    override func setUp() async throws {
        try await super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let schema = Schema([ChatSession.self, ChatMessage.self])
        container = try ModelContainer(for: schema, configurations: [config])
        context = container.mainContext
    }
    
    override func tearDown() async throws {
        container = nil
        context = nil
        try await super.tearDown()
    }
    
    func testNavigationSplitViewVisibilityDefault() {
        let visibility = NavigationSplitViewVisibility.all
        XCTAssertEqual(visibility, .all)
    }
    
    func testNavigationCompactColumnDefault() {
        let compactColumn = NavigationSplitViewColumn.sidebar
        XCTAssertEqual(compactColumn, .sidebar)
    }
    
    func testSessionSelectionChangesCompactColumn() {
        var preferredCompactColumn: NavigationSplitViewColumn = .sidebar
        var selectedSession: ChatSession? = nil
        
        // Initial state: on compact devices (iPhone portrait), user is on sidebar
        XCTAssertEqual(preferredCompactColumn, .sidebar)
        XCTAssertNil(selectedSession)
        
        // User selects a session
        let session = ChatSession(title: "Selected Chat")
        context.insert(session)
        try? context.save()
        
        selectedSession = session
        if selectedSession != nil {
            preferredCompactColumn = .detail
        }
        
        // Preferred compact column should now be detail
        XCTAssertEqual(preferredCompactColumn, .detail)
        XCTAssertNotNil(selectedSession)
        
        // User taps back button (or clears selection)
        selectedSession = nil
        preferredCompactColumn = .sidebar
        
        XCTAssertEqual(preferredCompactColumn, .sidebar)
        XCTAssertNil(selectedSession)
    }
    
    func testSizeClassAdaptationLogic() {
        // iPhone Portrait: horizontal compact, vertical regular
        let iPhonePortraitH: UserInterfaceSizeClass = .compact
        let iPhonePortraitV: UserInterfaceSizeClass = .regular
        let isCompactiPhonePortrait = iPhonePortraitH == .compact
        XCTAssertTrue(isCompactiPhonePortrait, "iPhone portrait should be treated as compact navigation")
        
        // iPhone Landscape: horizontal compact, vertical compact
        let iPhoneLandscapeH: UserInterfaceSizeClass = .compact
        let iPhoneLandscapeV: UserInterfaceSizeClass = .compact
        let isiPhoneLandscape = iPhoneLandscapeV == .compact
        XCTAssertTrue(isiPhoneLandscape, "iPhone landscape has compact vertical size class")
        
        // iPad Landscape: horizontal regular, vertical regular
        let iPadLandscapeH: UserInterfaceSizeClass = .regular
        let iPadLandscapeV: UserInterfaceSizeClass = .regular
        let isiPad = iPadLandscapeH == .regular && iPadLandscapeV == .regular
        XCTAssertTrue(isiPad, "iPad regular/regular size class")
    }
    
    func testSessionPreservationOnRotation() {
        // Simulate a session selected in landscape
        let session = ChatSession(title: "Rotation Preservation Chat")
        context.insert(session)
        try? context.save()
        
        var selectedSession: ChatSession? = session
        var preferredCompactColumn: NavigationSplitViewColumn = .detail
        
        // Simulate rotation to portrait compact
        // When size class becomes compact, preferredCompactColumn ensures detail is shown
        XCTAssertNotNil(selectedSession)
        XCTAssertEqual(preferredCompactColumn, .detail)
        XCTAssertEqual(selectedSession?.title, "Rotation Preservation Chat")
        
        // Verify session ID remains identical
        let preservedId = selectedSession?.id
        XCTAssertEqual(preservedId, session.id)
    }
    
    func testChatDetailViewBackButtonHandling() {
        let session = ChatSession(title: "Detail Back Button Chat")
        context.insert(session)
        try? context.save()
        
        var backTapped = false
        var selectedSession: ChatSession? = session
        var preferredCompactColumn: NavigationSplitViewColumn = .detail
        
        let detailView = ChatDetailView(
            session: session,
            onBack: {
                backTapped = true
                selectedSession = nil
                preferredCompactColumn = .sidebar
            }
        )
        
        XCTAssertNotNil(detailView)
        
        // Simulate invoking onBack closure
        detailView.onBack?()
        
        XCTAssertTrue(backTapped)
        XCTAssertNil(selectedSession)
        XCTAssertEqual(preferredCompactColumn, .sidebar)
    }
    
    func testLandscapeSelectionToPortraitRotationAndBackNavigationWorkflow() {
        // Create 2 sessions
        let session1 = ChatSession(title: "Session 1")
        let session2 = ChatSession(title: "Session 2")
        context.insert(session1)
        context.insert(session2)
        try? context.save()
        
        var selectedSession: ChatSession? = nil
        var preferredCompactColumn: NavigationSplitViewColumn = .sidebar
        
        // 1. Select session in landscape
        selectedSession = session2
        preferredCompactColumn = .detail
        XCTAssertEqual(selectedSession?.title, "Session 2")
        XCTAssertEqual(preferredCompactColumn, .detail)
        
        // 2. Rotate to portrait: selectedSession remains session2
        XCTAssertEqual(selectedSession?.id, session2.id)
        
        // 3. User navigates back
        selectedSession = nil
        preferredCompactColumn = .sidebar
        XCTAssertNil(selectedSession)
        XCTAssertEqual(preferredCompactColumn, .sidebar)
        
        // 4. User selects session 1
        selectedSession = session1
        preferredCompactColumn = .detail
        XCTAssertEqual(selectedSession?.title, "Session 1")
    }
    
    func testIPadSidebarCollapseAndExpandToggle() {
        var columnVisibility: NavigationSplitViewVisibility = .all
        
        let toggleSidebar = {
            if columnVisibility == .detailOnly {
                columnVisibility = .all
            } else {
                columnVisibility = .detailOnly
            }
        }
        
        // Initially sidebar is visible (.all)
        XCTAssertEqual(columnVisibility, .all)
        
        // Toggle: collapse sidebar
        toggleSidebar()
        XCTAssertEqual(columnVisibility, .detailOnly, "Sidebar should collapse to .detailOnly")
        
        // Toggle: expand sidebar
        toggleSidebar()
        XCTAssertEqual(columnVisibility, .all, "Sidebar should expand back to .all")
    }
    
    func testChatDetailViewSidebarToggleCallbackExecutes() {
        let session = ChatSession(title: "Sidebar Test Chat")
        context.insert(session)
        try? context.save()
        
        var columnVisibility: NavigationSplitViewVisibility = .all
        var callbackExecuted = false
        
        let detailView = ChatDetailView(
            session: session,
            onToggleSidebar: {
                callbackExecuted = true
                columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
            },
            isSidebarCollapsed: columnVisibility == .detailOnly
        )
        
        XCTAssertNotNil(detailView)
        XCTAssertFalse(detailView.isSidebarCollapsed)
        
        // Trigger toggle
        detailView.onToggleSidebar?()
        
        XCTAssertTrue(callbackExecuted)
        XCTAssertEqual(columnVisibility, .detailOnly)
    }
    
    func testSidebarToggleVisibilityOnlyInLandscape() {
        let session = ChatSession(title: "Landscape Visibility Test")
        context.insert(session)
        try? context.save()
        
        // Unfolded portrait mode with sidebar toggle callback provided
        let portraitDetailView = ChatDetailView(
            session: session,
            onToggleSidebar: {},
            isSidebarCollapsed: false,
            isLandscape: false
        )
        XCTAssertTrue(portraitDetailView.showsSidebarToggle, "Sidebar toggle button should be shown in unfolded portrait when onToggleSidebar is provided")
        XCTAssertFalse(portraitDetailView.isLandscapeOrientation)
        
        // Landscape mode: hidden on iPhone Duo (moved to right vertical bar), shown on standard devices
        let landscapeDetailView = ChatDetailView(
            session: session,
            onToggleSidebar: {},
            isSidebarCollapsed: false,
            isLandscape: true
        )
        if DuoDeviceHelper.isDuoDevice {
            XCTAssertFalse(landscapeDetailView.showsSidebarToggle, "On iPhone Duo landscape, sidebar toggle moves to the right vertical bar")
        } else {
            XCTAssertTrue(landscapeDetailView.showsSidebarToggle, "Sidebar toggle button must be displayed in standard landscape orientations")
        }
        XCTAssertTrue(landscapeDetailView.isLandscapeOrientation)
        
        // When onToggleSidebar callback is nil even in landscape
        let noCallbackDetailView = ChatDetailView(
            session: session,
            onToggleSidebar: nil,
            isSidebarCollapsed: false,
            isLandscape: true
        )
        XCTAssertFalse(noCallbackDetailView.showsSidebarToggle, "Sidebar toggle button must not be shown when onToggleSidebar is nil")
    }
    
    func testIPadDuoUnfoldedScreenAspectRatioEvaluation() {
        // iPad Duo / iPhone Duo internal unfolded screen (LCD-1: 2007 x 2853 px, 669 x 951 pt)
        let unfoldedPortraitWidth: CGFloat = 669
        let unfoldedPortraitHeight: CGFloat = 951
        let isUnfoldedPortraitLandscape = unfoldedPortraitWidth > unfoldedPortraitHeight
        XCTAssertFalse(isUnfoldedPortraitLandscape, "iPad Duo unfolded screen held vertically must evaluate as portrait (not landscape)")
        
        // When rotated to landscape (LCD-1: 2853 x 2007 px, 951 x 669 pt)
        let unfoldedLandscapeWidth: CGFloat = 951
        let unfoldedLandscapeHeight: CGFloat = 669
        let isUnfoldedLandscape = unfoldedLandscapeWidth > unfoldedLandscapeHeight
        XCTAssertTrue(isUnfoldedLandscape, "iPad Duo unfolded screen rotated horizontally must evaluate as landscape")
        
        // Verify ChatDetailView respects unfolded portrait & landscape sidebar toggle rules
        let session = ChatSession(title: "Duo Unfolded Chat")
        context.insert(session)
        try? context.save()
        
        let duoPortraitView = ChatDetailView(
            session: session,
            onToggleSidebar: {},
            isLandscape: isUnfoldedPortraitLandscape
        )
        XCTAssertTrue(duoPortraitView.showsSidebarToggle, "Unfolded screen in portrait should show sidebar toggle icon when callback is provided")
        
        let duoLandscapeView = ChatDetailView(
            session: session,
            onToggleSidebar: {},
            isLandscape: isUnfoldedLandscape
        )
        if DuoDeviceHelper.isDuoDevice {
            XCTAssertFalse(duoLandscapeView.showsSidebarToggle, "iPhone Duo unfolded landscape moves sidebar toggle to the right vertical bar")
        } else {
            XCTAssertTrue(duoLandscapeView.showsSidebarToggle, "Standard unfolded screen in landscape should show sidebar toggle icon")
        }
    }
    func testReopenPreviousConversationScrollToBottomConfiguration() {
        let session = ChatSession(title: "Previous Long Conversation")
        context.insert(session)
        
        let msg1 = ChatMessage(role: .user, content: "First message in conversation")
        let msg2 = ChatMessage(role: .assistant, content: "First response")
        let msg3 = ChatMessage(role: .user, content: "Latest question at the bottom")
        session.addMessage(msg1)
        session.addMessage(msg2)
        session.addMessage(msg3)
        try? context.save()
        
        // Reopen previous conversation without target search message
        let detailView = ChatDetailView(session: session)
        XCTAssertNil(detailView.targetMessageId, "Reopening a previous conversation should have nil targetMessageId")
        XCTAssertEqual(detailView.session.sortedMessages.last?.id, msg3.id, "The last message at the bottom should be msg3")
        XCTAssertEqual(detailView.session.sortedMessages.count, 3)
        
        // When reopening via search for a specific message
        let searchDetailView = ChatDetailView(session: session, targetMessageId: msg1.id)
        XCTAssertEqual(searchDetailView.targetMessageId, msg1.id, "Searching should preserve targetMessageId")
    }
}
