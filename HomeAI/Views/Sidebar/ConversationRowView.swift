import SwiftUI

public struct ConversationRowView: View {
    public let session: ChatSession
    public var onRename: (() -> Void)? = nil
    @ObservedObject private var connection = ConnectionManager.shared
    
    public init(session: ChatSession, onRename: (() -> Void)? = nil) {
        self.session = session
        self.onRename = onRename
    }
    
    public var body: some View {
        HStack(spacing: 8) {
            if connection.isScreenshotsEnabled,
               let path = session.screenshotPath {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(path)
                if let uiImage = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(previewBorderColor, lineWidth: 1))
                } else {
                    defaultIcon
                }
            } else {
                defaultIcon
            }
            
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 4) {
                    Text(session.title.isEmpty ? "New Conversation" : session.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Color.themeText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    
                    if let onRename = onRename {
                        Button {
                            onRename()
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(Color.themeSecondaryText.opacity(0.85))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.primary.opacity(0.06)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Rename conversation")
                        .accessibilityIdentifier("RenameConversationRowButton")
                    }
                }
                
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(session.lastMessageSnippet)
                        .font(.system(size: 12))
                        .foregroundColor(Color.themeSecondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    
                    Text(session.updatedAt, style: .time)
                        .font(.system(size: 10))
                        .foregroundColor(Color.themeSecondaryText.opacity(0.85))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 3)
    }
    
    private var defaultIcon: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7)
                .fill(previewBackgroundColor)
            
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    Image(systemName: "bubble.left.fill")
                        .font(.system(size: 6))
                        .foregroundColor(.blue)
                    Text(session.title.isEmpty ? "New Conversation" : session.title)
                        .font(.system(size: 5.5, weight: .bold))
                        .foregroundColor(Color.themeText)
                        .lineLimit(1)
                }
                
                Text(session.lastMessageSnippet)
                    .font(.system(size: 4.5))
                    .foregroundColor(Color.themeSecondaryText)
                    .lineLimit(2)
                    .lineSpacing(1)
            }
            .padding(3.5)
        }
        .frame(width: 44, height: 36)
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(previewBorderColor, lineWidth: 1))
    }
    
    private var previewBackgroundColor: Color {
        if connection.appTheme == "warm_navy" {
            return Color(red: 30/255, green: 41/255, blue: 59/255) // Slate 800
        } else if connection.appTheme == "dark" {
            return Color(UIColor.secondarySystemGroupedBackground)
        } else if connection.appTheme == "light" {
            return Color(UIColor.tertiarySystemGroupedBackground)
        } else {
            return Color.themeSurfaceVariant
        }
    }
    
    private var previewBorderColor: Color {
        if connection.appTheme == "warm_navy" {
            return Color.white.opacity(0.12)
        } else {
            return Color.primary.opacity(0.08)
        }
    }
}
