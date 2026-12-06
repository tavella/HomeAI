import SwiftUI
import UIKit

public struct ToolCallStatusPillView: View {
    private let serverName: String?
    private let toolName: String
    private let argumentsText: String
    private let outputText: String?
    private let isRunning: Bool
    private let isError: Bool
    private let durationMs: Int?
    
    @State private var isExpanded: Bool = false
    @State private var isCopied: Bool = false
    
    /// Persisted tool result initializer for `role == .tool` messages.
    public init(message: ChatMessage) {
        if let meta = message.mcpToolMetadata {
            self.serverName = meta.serverName
            self.toolName = meta.rawToolName
            self.argumentsText = meta.arguments
            self.outputText = message.content
            self.isRunning = false
            self.isError = meta.isError
            self.durationMs = meta.durationMs
        } else {
            let fallbackName = message.name ?? "tool"
            let info = MCPClientManager.shared.displayInfo(forExposedToolName: fallbackName)
            self.serverName = info.serverName
            self.toolName = info.toolName
            self.argumentsText = ""
            self.outputText = message.content
            self.isRunning = false
            self.isError = message.isFailed
            self.durationMs = nil
        }
    }
    
    /// Live in-progress initializer while an MCP tool call is executing.
    public init(activeStatus: ChatViewModel.ActiveToolCallStatus) {
        self.serverName = activeStatus.serverName
        self.toolName = activeStatus.toolName
        self.argumentsText = activeStatus.arguments
        self.outputText = nil
        self.isRunning = true
        self.isError = false
        self.durationMs = nil
    }
    
    private var statusTint: Color {
        if isRunning { return .blue }
        if isError { return .orange }
        return .teal
    }
    
    public var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isRunning {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(statusTint)
                        } else {
                            Image(systemName: isError ? "exclamationmark.triangle.fill" : "wrench.and.screwdriver.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(statusTint)
                        }
                        
                        if let serverName = serverName, !serverName.isEmpty {
                            Text(serverName)
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(statusTint.opacity(0.15)))
                                .foregroundColor(statusTint)
                                .lineLimit(1)
                        }
                        
                        Text(toolName)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.themeText)
                            .lineLimit(1)
                        
                        if !isRunning {
                            Image(systemName: isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(isError ? .red : .green)
                        }
                        
                        if let durationMs = durationMs {
                            Text("\(durationMs) ms")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(Color.themeSecondaryText)
                        }
                        
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Color.themeSecondaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ToolCallStatusPill_\(toolName)")
                
                if isExpanded {
                    VStack(alignment: .leading, spacing: 8) {
                        if !argumentsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Arguments")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(Color.themeSecondaryText)
                                
                                ScrollView {
                                    Text(Self.prettyJSONIfPossible(argumentsText))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(Color.themeText)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxHeight: 110)
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.primary.opacity(0.05))
                                )
                            }
                        }
                        
                        if let outputText = outputText, !outputText.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("Output")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(Color.themeSecondaryText)
                                    Spacer()
                                    Button {
                                        UIPasteboard.general.string = outputText
                                        isCopied = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                            isCopied = false
                                        }
                                    } label: {
                                        Label(isCopied ? "Copied" : "Copy Output", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundColor(isCopied ? .green : .blue)
                                    }
                                    .buttonStyle(.plain)
                                }
                                
                                ScrollView {
                                    Text(Self.prettyJSONIfPossible(outputText))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(isError ? .red : Color.themeText)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxHeight: 180)
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.primary.opacity(0.05))
                                )
                            }
                        } else if isRunning {
                            Text("Executing tool on server...")
                                .font(.caption2)
                                .foregroundColor(Color.themeSecondaryText)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .liquidGlass(cornerRadius: isExpanded ? 14 : 16, strokeOpacity: 0.7, tint: statusTint)
            
            Spacer(minLength: 24)
        }
    }
    
    private static func prettyJSONIfPossible(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(obj),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: pretty, encoding: .utf8) else {
            return raw
        }
        return str
    }
}
