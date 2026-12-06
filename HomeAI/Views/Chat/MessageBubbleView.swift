import SwiftUI
import UIKit

public struct MessageBubbleView: View {
    public let message: ChatMessage
    public let modelName: String
    public let isSearchingWeb: Bool
    public let webSearchStatus: String?
    public let isHighlighted: Bool
    public let onTapAttachment: (MessageAttachment) -> Void
    public let onRetry: (() -> Void)?
    @ObservedObject private var connection = ConnectionManager.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    
    @State private var isCopied = false
    
    public init(
        message: ChatMessage,
        modelName: String,
        isSearchingWeb: Bool = false,
        webSearchStatus: String? = nil,
        isHighlighted: Bool = false,
        onTapAttachment: @escaping (MessageAttachment) -> Void
    ) {
        self.message = message
        self.modelName = modelName
        self.isSearchingWeb = isSearchingWeb
        self.webSearchStatus = webSearchStatus
        self.isHighlighted = isHighlighted
        self.onTapAttachment = onTapAttachment
        self.onRetry = nil
    }
    
    public init(
        message: ChatMessage,
        modelName: String,
        isSearchingWeb: Bool = false,
        webSearchStatus: String? = nil,
        isHighlighted: Bool = false,
        onTapAttachment: @escaping (MessageAttachment) -> Void,
        onRetry: (() -> Void)? = nil
    ) {
        self.message = message
        self.modelName = modelName
        self.isSearchingWeb = isSearchingWeb
        self.webSearchStatus = webSearchStatus
        self.isHighlighted = isHighlighted
        self.onTapAttachment = onTapAttachment
        self.onRetry = onRetry
    }
    
    public var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 24) }
            
            VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 6) {
                let imageAttachments = message.attachments.filter { $0.attachmentType == .image }
                let documentAttachments = message.attachments.filter { $0.attachmentType == .document }
                
                // If there is exactly 1 image and no docs, display as primary large image
                if imageAttachments.count == 1 && documentAttachments.isEmpty,
                   let singleImage = imageAttachments.first,
                   let uiImage = singleImage.uiImage {
                    Button {
                        onTapAttachment(singleImage)
                    } label: {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 240, maxHeight: 240)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [Color.white.opacity(0.4), Color.clear, Color.blue.opacity(0.2)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 1
                                    )
                            )
                            .shadow(color: Color.black.opacity(0.12), radius: 6, x: 0, y: 3)
                    }
                } else if imageAttachments.isEmpty, let data = message.imageData, let uiImage = UIImage(data: data) {
                    // Legacy fallback for messages created before multi-attachment support
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: 240, maxHeight: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.4), Color.clear, Color.blue.opacity(0.2)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1
                                )
                        )
                        .shadow(color: Color.black.opacity(0.12), radius: 6, x: 0, y: 3)
                }
                
                // Attachments row (for multi-image messages and document attachments)
                let displayAttachments = (imageAttachments.count == 1 && documentAttachments.isEmpty) ? [] : message.attachments
                if !displayAttachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(displayAttachments) { attachment in
                                Button {
                                    onTapAttachment(attachment)
                                } label: {
                                    if attachment.attachmentType == .image, let uiImage = attachment.uiImage {
                                        Image(uiImage: uiImage)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 140, height: 140)
                                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .strokeBorder(
                                                        LinearGradient(
                                                            colors: [Color.white.opacity(0.4), Color.clear, Color.blue.opacity(0.2)],
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        ),
                                                        lineWidth: 1
                                                    )
                                            )
                                            .shadow(color: Color.black.opacity(0.12), radius: 6, x: 0, y: 3)
                                    } else {
                                        HStack(spacing: 8) {
                                            Image(systemName: "doc.fill")
                                                .font(.system(size: 20))
                                                .foregroundColor(.blue)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(attachment.fileName)
                                                    .font(.caption)
                                                    .fontWeight(.semibold)
                                                    .lineLimit(1)
                                                Text(attachment.formattedFileSize)
                                                    .font(.caption2)
                                                    .foregroundColor(.secondary)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .liquidGlass(cornerRadius: 12, strokeOpacity: 0.5)
                                    }
                                }
                            }
                        }
                    }
                }
                
                // Message Content
                if !message.content.isEmpty {
                    MarkdownContentView(content: message.content, isUser: message.role == .user)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .liquidGlassMessageBubble(isUser: message.role == .user)
                        .overlay(
                            RoundedRectangle(cornerRadius: 19, style: .continuous)
                                .stroke(isHighlighted ? Color.yellow : Color.clear, lineWidth: 2)
                                .shadow(color: isHighlighted ? Color.yellow.opacity(0.8) : Color.clear, radius: 8)
                        )
                        .scaleEffect(isHighlighted ? 1.03 : 1.0)
                        .animation(.easeInOut(duration: 0.3), value: isHighlighted)
                        .contextMenu {
                            Button {
                                copyContent()
                                withAnimation {
                                    isCopied = true
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    withAnimation {
                                        isCopied = false
                                    }
                                }
                            } label: {
                                Label("Copy Text", systemImage: "doc.on.doc")
                            }
                            ShareLink(item: message.content) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            if message.isFailed, let onRetry = onRetry {
                                Button {
                                    onRetry()
                                } label: {
                                    Label("Retry", systemImage: "arrow.clockwise")
                                }
                            }
                        }
                    
                    // Grounding / Web Search Badge - ONLY shown when inference server made a web call
                    if message.role == .assistant, let metaJson = message.groundingMetadataJson,
                       let metaData = metaJson.data(using: .utf8),
                       let dict = try? JSONSerialization.jsonObject(with: metaData) as? [String: Any],
                       let title = dict["title"] as? String {
                        HStack(spacing: 4) {
                            Image(systemName: (dict["isWeather"] as? Bool == true) ? "cloud.sun.fill" : "globe")
                                .font(.system(size: 10))
                            Text(title)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.blue.opacity(0.12)))
                        .foregroundColor(.blue)
                    }
                } else if message.isStreaming {
                    HStack(spacing: 8) {
                        TypingIndicatorView()
                        if isSearchingWeb {
                            HStack(spacing: 4) {
                                Image(systemName: "network")
                                    .font(.system(size: 11))
                                    .foregroundColor(.blue)
                                Text(webSearchStatus ?? "\(modelName) is searching the web...")
                                    .font(.caption2)
                                    .foregroundColor(.blue)
                            }
                            .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .liquidGlassMessageBubble(isUser: false)
                }
                
                // Failure Notice & Inline Retry
                if message.isFailed {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(.red)
                        Text("Message generation failed")
                            .font(.caption2)
                            .foregroundColor(.red)
                        
                        Spacer()
                        
                        if let onRetry = onRetry {
                            Button {
                                onRetry()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.caption2)
                                    Text("Retry")
                                        .font(.caption2)
                                        .fontWeight(.semibold)
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.red.opacity(0.85)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.red.opacity(0.1))
                    )
                }
                
                // Action Buttons Row: Prominent, easy-to-tap Copy & Share buttons
                if !message.content.isEmpty && !message.isStreaming {
                    HStack(spacing: 8) {
                        if message.role == .user { Spacer() }
                        copyButton
                        shareButton
                        if message.isFailed, let onRetry = onRetry {
                            retryButton(onRetry)
                        }
                    }
                    .padding(.top, 2)
                    .padding(.bottom, 2)
                }
                
                // Footer: Timestamp, Model Name & Token Count
                HStack(spacing: 6) {
                    if message.role == .assistant && !message.isStreaming {
                        Text(modelName)
                            .font(.caption2)
                            .foregroundColor(Color.themeSecondaryText)
                    }
                    
                    Text(message.timestamp, style: .time)
                        .font(.caption2)
                        .foregroundColor(Color.themeSecondaryText)
                    
                    if let tokens = message.tokenCount, tokens > 0 {
                        Text("• \(tokens) tokens")
                            .font(.caption2)
                            .foregroundColor(Color.themeSecondaryText)
                    }
                }
                .padding(.horizontal, 4)
            }
            
            if message.role == .assistant { Spacer(minLength: 24) }
        }
    }
    
    // MARK: - Action Buttons
    
    private var copyButton: some View {
        Button {
            copyContent()
            withAnimation(.easeInOut(duration: 0.2)) {
                isCopied = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isCopied = false
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
                Text(isCopied ? "Copied" : "Copy")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(isCopied ? .green : Color.themeSecondaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(isCopied ? Color.green.opacity(0.12) : Color.themeSurface.opacity(0.85))
            )
            .overlay(
                Capsule()
                    .stroke(isCopied ? Color.green.opacity(0.3) : Color.primary.opacity(0.08), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("CopyMessageButton")
        .accessibilityLabel("Copy message")
    }
    
    private var shareButton: some View {
        ShareLink(item: message.content) {
            HStack(spacing: 4) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 12, weight: .medium))
                Text("Share")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(Color.themeSecondaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Color.themeSurface.opacity(0.85))
            )
            .overlay(
                Capsule()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ShareMessageButton")
        .accessibilityLabel("Share message")
    }
    
    private func retryButton(_ onRetry: @escaping () -> Void) -> some View {
        Button {
            onRetry()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                Text("Retry")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.red.opacity(0.85)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("RetryMessageButton")
        .accessibilityLabel("Retry failed message")
    }
    
    public func copyContent() {
        UIPasteboard.general.string = message.content
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
