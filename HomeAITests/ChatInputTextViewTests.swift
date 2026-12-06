import XCTest
import SwiftUI
import UIKit
@testable import HomeAI

@MainActor
final class ChatInputTextViewTests: XCTestCase {
    
    func testCustomUITextViewKeyCommandsConfiguration() {
        let textView = CustomUITextView()
        guard let commands = textView.keyCommands else {
            XCTFail("keyCommands should not be nil")
            return
        }
        
        XCTAssertEqual(commands.count, 1)
        
        let cmdSendCommand = commands.first(where: { $0.input == "\r" && $0.modifierFlags.contains(.command) })
        XCTAssertNotNil(cmdSendCommand, "Command-Return key command should exist for hardware submit")
        XCTAssertEqual(cmdSendCommand?.wantsPriorityOverSystemBehavior, true, "Command-Return key command must take priority")
    }
    
    func testHardwareCommandReturnKeyTriggersOnCommit() {
        let textView = CustomUITextView()
        var commitTriggered = false
        textView.onCommit = {
            commitTriggered = true
        }
        
        textView.handleHardwareCommandReturnKey()
        XCTAssertTrue(commitTriggered, "handleHardwareCommandReturnKey must trigger onCommit callback")
    }
    
    func testHardwareReturnKeyInsertsNewline() {
        let textView = CustomUITextView()
        textView.text = "Hello"
        
        textView.handleHardwareReturnKey()
        XCTAssertEqual(textView.text, "Hello\n", "handleHardwareReturnKey must insert newline only")
    }
    
    func testHardwareShiftReturnKeyInsertsNewline() {
        let textView = CustomUITextView()
        textView.text = "First Line"
        
        textView.handleHardwareShiftReturnKey()
        XCTAssertEqual(textView.text, "First Line\n", "handleHardwareShiftReturnKey must append newline")
    }
    
    func testTextViewDelegateShouldChangeTextInAllowsNewline() {
        var bindingText = ""
        var commitTriggered = false
        let representable = ChatInputTextView(
            text: Binding(get: { bindingText }, set: { bindingText = $0 }),
            onCommit: { commitTriggered = true }
        )
        
        let coordinator = representable.makeCoordinator()
        let textView = CustomUITextView()
        textView.delegate = coordinator
        textView.onCommit = { commitTriggered = true }
        
        // Scenario 1: Return key pressed without Shift (should insert newline, NOT commit)
        textView.isShiftDown = false
        let allowChangeNoShift = coordinator.textView(textView, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementText: "\n")
        
        XCTAssertTrue(allowChangeNoShift, "Return without shift must be allowed to insert newline")
        XCTAssertFalse(commitTriggered, "Return without shift must NOT invoke onCommit")
        
        // Scenario 2: Return key pressed with Shift (should insert newline, NOT commit)
        commitTriggered = false
        textView.isShiftDown = true
        let allowChangeWithShift = coordinator.textView(textView, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementText: "\n")
        
        XCTAssertTrue(allowChangeWithShift, "Return with shift must be allowed to insert newline")
        XCTAssertFalse(commitTriggered, "Return with shift must NOT invoke onCommit")
    }
    
    func testPlaceholderVisibility() {
        let textView = CustomUITextView()
        textView.placeholder = "Type message..."
        
        textView.text = ""
        textView.updatePlaceholderVisibility()
        XCTAssertFalse(textView.placeholderLabel.isHidden, "Placeholder should be visible when text is empty")
        
        textView.text = "Hello"
        textView.updatePlaceholderVisibility()
        XCTAssertTrue(textView.placeholderLabel.isHidden, "Placeholder should be hidden when text is present")
    }
    
    func testDynamicHeightClampedBetweenMinAndMax() {
        let textView = CustomUITextView()
        textView.minHeight = 36
        textView.maxHeight = 110
        
        textView.text = ""
        let initialSize = textView.intrinsicContentSize
        XCTAssertEqual(initialSize.height, 36)
        
        textView.text = String(repeating: "Lots of long text that wraps across multiple lines and expands the input box. ", count: 20)
        let largeSize = textView.intrinsicContentSize
        XCTAssertEqual(largeSize.height, 110)
    }
    
    func testPasteConfigurationSupportsImages() {
        let textView = CustomUITextView()
        textView.onPasteImage = { _ in }
        XCTAssertNotNil(textView.pasteConfiguration)
        
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10))
        let testImage = renderer.image { ctx in
            ctx.cgContext.setFillColor(UIColor.blue.cgColor)
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        let provider = NSItemProvider(object: testImage)
        XCTAssertTrue(textView.canPaste([provider]))
    }
    
    func testPasteImageTriggersCallback() {
        let textView = CustomUITextView()
        var pastedImage: UIImage?
        textView.onPasteImage = { image in
            pastedImage = image
        }
        
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10))
        let testImage = renderer.image { ctx in
            ctx.cgContext.setFillColor(UIColor.red.cgColor)
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        }
        UIPasteboard.general.image = testImage
        
        XCTAssertTrue(textView.pasteboardHasImage())
        XCTAssertTrue(textView.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        
        textView.paste(nil)
        XCTAssertNotNil(pastedImage)
        
        UIPasteboard.general.items = []
    }
    
    func testPasteTextDoesNotTriggerImageCallback() {
        let textView = CustomUITextView()
        var pastedImage: UIImage?
        textView.onPasteImage = { image in
            pastedImage = image
        }
        
        UIPasteboard.general.string = "Just plain text"
        
        XCTAssertFalse(textView.pasteboardHasImage())
        XCTAssertNil(pastedImage)
        
        UIPasteboard.general.items = []
    }
}
