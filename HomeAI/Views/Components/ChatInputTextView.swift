import SwiftUI
import UIKit

public struct ChatInputTextView: UIViewRepresentable {
    @Binding public var text: String
    @Binding public var dynamicHeight: CGFloat
    public var placeholder: String
    public var minHeight: CGFloat
    public var maxHeight: CGFloat
    public var onPasteImage: ((UIImage) -> Void)?
    public var onPasteTextAttachment: ((String, String) -> Void)?
    public var onCommit: () -> Void
    
    public init(
        text: Binding<String>,
        dynamicHeight: Binding<CGFloat> = .constant(36),
        placeholder: String = "Message HomeAI...",
        minHeight: CGFloat = 36,
        maxHeight: CGFloat = 110,
        onPasteImage: ((UIImage) -> Void)? = nil,
        onPasteTextAttachment: ((String, String) -> Void)? = nil,
        onCommit: @escaping () -> Void
    ) {
        self._text = text
        self._dynamicHeight = dynamicHeight
        self.placeholder = placeholder
        self.minHeight = minHeight
        self.maxHeight = maxHeight
        self.onPasteImage = onPasteImage
        self.onPasteTextAttachment = onPasteTextAttachment
        self.onCommit = onCommit
    }
    
    public func makeUIView(context: Context) -> CustomUITextView {
        let textView = CustomUITextView()
        textView.delegate = context.coordinator
        textView.onCommit = onCommit
        textView.onPasteImage = onPasteImage
        textView.onPasteTextAttachment = onPasteTextAttachment
        textView.placeholder = placeholder
        textView.minHeight = minHeight
        textView.maxHeight = maxHeight
        textView.font = UIFont.preferredFont(forTextStyle: .body)
        textView.backgroundColor = .clear
        textView.textColor = UIColor(Color.themeText)
        textView.tintColor = .systemBlue
        textView.isScrollEnabled = false
        textView.returnKeyType = .default
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
        textView.textContainer.lineFragmentPadding = 0
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.setContentHuggingPriority(.defaultHigh, for: .vertical)
        return textView
    }
    
    public func updateUIView(_ uiView: CustomUITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
            uiView.updatePlaceholderVisibility()
        }
        uiView.placeholder = placeholder
        uiView.minHeight = minHeight
        uiView.maxHeight = maxHeight
        uiView.textColor = UIColor(Color.themeText)
        uiView.onCommit = onCommit
        uiView.onPasteImage = onPasteImage
        uiView.onPasteTextAttachment = onPasteTextAttachment
        
        if uiView.text != context.coordinator.lastMeasuredText || abs(uiView.bounds.width - context.coordinator.lastMeasuredWidth) > 1 {
            context.coordinator.recalculateHeight(for: uiView)
        }
    }
    
    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: CustomUITextView, context: Context) -> CGSize? {
        let targetWidth = proposal.width ?? 300
        if uiView.text.count > 300 {
            return CGSize(width: targetWidth, height: maxHeight)
        }
        let fitted = uiView.sizeThatFits(CGSize(width: targetWidth, height: maxHeight + 20))
        let clampedHeight = min(max(fitted.height, minHeight), maxHeight)
        return CGSize(width: targetWidth, height: clampedHeight)
    }
    
    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    public class Coordinator: NSObject, UITextViewDelegate {
        var parent: ChatInputTextView
        var lastMeasuredText: String = "\0"
        var lastMeasuredWidth: CGFloat = -1
        
        init(_ parent: ChatInputTextView) {
            self.parent = parent
        }
        
        public func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            if let customTV = textView as? CustomUITextView {
                customTV.updatePlaceholderVisibility()
                recalculateHeight(for: customTV)
            }
        }
        
        public func recalculateHeight(for textView: UITextView) {
            lastMeasuredText = textView.text
            lastMeasuredWidth = textView.bounds.width
            let fallbackWidth: CGFloat = {
                if let scene = textView.window?.windowScene {
                    return max(200, scene.coordinateSpace.bounds.width - 120)
                }
                if let windowScene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                    return max(200, windowScene.coordinateSpace.bounds.width - 120)
                }
                return 300
            }()
            let width = textView.bounds.width > 0 ? textView.bounds.width : fallbackWidth
            
            // Fast path: if text is long, clamp dynamicHeight to maxHeight immediately
            if textView.text.count > 300 {
                if abs(parent.dynamicHeight - parent.maxHeight) > 0.5 {
                    DispatchQueue.main.async {
                        self.parent.dynamicHeight = self.parent.maxHeight
                    }
                }
                if !textView.isScrollEnabled {
                    textView.isScrollEnabled = true
                }
                return
            }
            
            let fitted = textView.sizeThatFits(CGSize(width: width, height: parent.maxHeight + 20))
            let newHeight = min(max(fitted.height, parent.minHeight), parent.maxHeight)
            let shouldScroll = fitted.height > parent.maxHeight
            if textView.isScrollEnabled != shouldScroll {
                textView.isScrollEnabled = shouldScroll
            }
            
            if abs(parent.dynamicHeight - newHeight) > 0.5 {
                DispatchQueue.main.async {
                    self.parent.dynamicHeight = newHeight
                }
            }
        }
        
        public func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            // Return / Enter key creates new lines only; sending is handled via the submit button (or Cmd+Return)
            return true
        }
    }
}

public final class CustomUITextView: UITextView {
    public var onCommit: (() -> Void)?
    public var onPasteImage: ((UIImage) -> Void)?
    public var onPasteTextAttachment: ((String, String) -> Void)?
    public var minHeight: CGFloat = 36
    public var maxHeight: CGFloat = 110
    public var isShiftDown: Bool = false
    
    public var placeholder: String = "" {
        didSet { placeholderLabel.text = placeholder }
    }
    
    public let placeholderLabel: UILabel = {
        let label = UILabel()
        label.textColor = UIColor(Color.themeSecondaryText)
        label.font = UIFont.preferredFont(forTextStyle: .body)
        label.isUserInteractionEnabled = false
        return label
    }()
    
    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        setupPlaceholder()
        setupPasteConfiguration()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupPlaceholder()
        setupPasteConfiguration()
    }
    
    private func setupPasteConfiguration() {
        let config = UIPasteConfiguration(forAccepting: UIImage.self)
        config.addTypeIdentifiers(forAccepting: NSString.self)
        config.addTypeIdentifiers(forAccepting: NSAttributedString.self)
        self.pasteConfiguration = config
    }
    
    private func setupPlaceholder() {
        addSubview(placeholderLabel)
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            placeholderLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8)
        ])
    }
    
    public func updatePlaceholderVisibility() {
        placeholderLabel.isHidden = !text.isEmpty
    }
    
    // MARK: - Paste Support for Images
    
    public func pasteboardHasImage() -> Bool {
        if UIPasteboard.general.hasImages || UIPasteboard.general.image != nil {
            return true
        }
        let imageTypes = [
            "public.image",
            "public.png",
            "public.jpeg",
            "public.heic",
            "public.tiff",
            "com.compuserve.gif"
        ]
        return UIPasteboard.general.contains(pasteboardTypes: imageTypes)
    }
    
    public func extractImagesFromPasteboard() -> [UIImage] {
        var images: [UIImage] = []
        
        if let pasteboardImages = UIPasteboard.general.images, !pasteboardImages.isEmpty {
            return pasteboardImages
        }
        
        if let singleImage = UIPasteboard.general.image {
            return [singleImage]
        }
        
        let imageTypes = [
            "public.png",
            "public.jpeg",
            "public.heic",
            "public.tiff",
            "com.compuserve.gif",
            "public.image"
        ]
        for type in imageTypes {
            if let data = UIPasteboard.general.data(forPasteboardType: type),
               let img = UIImage(data: data) {
                images.append(img)
                break
            }
        }
        
        return images
    }
    
    override public func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)) {
            if onPasteImage != nil && pasteboardHasImage() {
                return true
            }
        }
        return super.canPerformAction(action, withSender: sender)
    }
    
    override public func paste(_ sender: Any?) {
        if let onPasteImage = onPasteImage, pasteboardHasImage() {
            let images = extractImagesFromPasteboard()
            if !images.isEmpty {
                for img in images {
                    onPasteImage(img)
                }
                return
            }
            if let itemProviders = UIPasteboard.general.itemProviders as [NSItemProvider]? {
                var handled = false
                for provider in itemProviders {
                    if provider.canLoadObject(ofClass: UIImage.self) {
                        handled = true
                        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                            if let img = object as? UIImage {
                                DispatchQueue.main.async {
                                    self?.onPasteImage?(img)
                                }
                            }
                        }
                    }
                }
                if handled {
                    return
                }
            }
        }
        
        if let onPasteTextAttachment = onPasteTextAttachment,
           let text = UIPasteboard.general.string,
           DiagnosticDataProcessor.shouldAttachAsDocument(text: text) {
            let name = DiagnosticDataProcessor.suggestedFileName(for: text)
            onPasteTextAttachment(text, name)
            return
        }
        
        super.paste(sender)
    }
    
    override public func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        if onPasteImage != nil {
            for provider in itemProviders {
                if provider.canLoadObject(ofClass: UIImage.self) {
                    return true
                }
            }
        }
        if onPasteTextAttachment != nil {
            for provider in itemProviders {
                if provider.canLoadObject(ofClass: String.self) {
                    return true
                }
            }
        }
        return super.canPaste(itemProviders)
    }
    
    override public func paste(itemProviders: [NSItemProvider]) {
        var handledImage = false
        if onPasteImage != nil {
            for provider in itemProviders {
                if provider.canLoadObject(ofClass: UIImage.self) {
                    handledImage = true
                    provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                        if let image = object as? UIImage {
                            DispatchQueue.main.async {
                                self?.onPasteImage?(image)
                            }
                        }
                    }
                }
            }
        }
        if handledImage { return }
        
        if let onPasteTextAttachment = onPasteTextAttachment,
           let text = UIPasteboard.general.string,
           DiagnosticDataProcessor.shouldAttachAsDocument(text: text) {
            let name = DiagnosticDataProcessor.suggestedFileName(for: text)
            onPasteTextAttachment(text, name)
            return
        }
        
        if onPasteTextAttachment != nil {
            for provider in itemProviders {
                if provider.canLoadObject(ofClass: String.self) {
                    _ = provider.loadObject(ofClass: String.self) { [weak self] string, _ in
                        if let text = string, DiagnosticDataProcessor.shouldAttachAsDocument(text: text) {
                            DispatchQueue.main.async {
                                let name = DiagnosticDataProcessor.suggestedFileName(for: text)
                                self?.onPasteTextAttachment?(text, name)
                            }
                        } else if let text = string {
                            DispatchQueue.main.async {
                                self?.insertText(text)
                            }
                        }
                    }
                    return
                }
            }
        }
        
        super.paste(itemProviders: itemProviders)
    }
    
    override public var intrinsicContentSize: CGSize {
        if text.count > 300 {
            return CGSize(width: UIView.noIntrinsicMetric, height: maxHeight)
        }
        let targetWidth = bounds.width > 0 ? bounds.width : 300
        let fittedSize = sizeThatFits(CGSize(width: targetWidth, height: maxHeight + 20))
        let clampedHeight = min(max(fittedSize.height, minHeight), maxHeight)
        return CGSize(width: UIView.noIntrinsicMetric, height: clampedHeight)
    }
    
    // MARK: - Key Commands for Hardware Keyboard Interception
    override public var keyCommands: [UIKeyCommand]? {
        let sendCommand = UIKeyCommand(
            input: "\r",
            modifierFlags: .command,
            action: #selector(handleHardwareCommandReturnKey)
        )
        sendCommand.wantsPriorityOverSystemBehavior = true
        return [sendCommand]
    }
    
    @objc public func handleHardwareCommandReturnKey() {
        onCommit?()
    }
    
    @objc public func handleHardwareReturnKey() {
        insertText("\n")
        delegate?.textViewDidChange?(self)
    }
    
    @objc public func handleHardwareShiftReturnKey() {
        insertText("\n")
        delegate?.textViewDidChange?(self)
    }
    
    // MARK: - Track Shift Modifier Key in Presses
    override public func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if let event = event {
            isShiftDown = event.modifierFlags.contains(.shift)
        }
        super.pressesBegan(presses, with: event)
    }
    
    override public func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if let event = event {
            isShiftDown = event.modifierFlags.contains(.shift)
        }
        super.pressesChanged(presses, with: event)
    }
    
    override public func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if let event = event {
            isShiftDown = event.modifierFlags.contains(.shift)
        } else {
            isShiftDown = false
        }
        super.pressesEnded(presses, with: event)
    }
    
    override public func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        isShiftDown = false
        super.pressesCancelled(presses, with: event)
    }
}
