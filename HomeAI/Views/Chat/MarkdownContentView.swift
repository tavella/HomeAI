import SwiftUI
import UIKit

public enum MarkdownBlock: Identifiable, Equatable {
    case heading(level: Int, text: String)
    case paragraph(text: String)
    case codeBlock(language: String, code: String)
    case bulletList(items: [ListItem])
    case numberedList(items: [ListItem])
    case blockquote(text: String)
    case divider
    case table(headers: [String], rows: [[String]])
    
    public struct ListItem: Identifiable, Equatable {
        public let id: String
        public let indentLevel: Int
        public let text: String
        public let number: Int?
        /// Task-list state: non-nil for `- [ ]` / `- [x]` items (GitHub task lists).
        public let checked: Bool?
        
        public init(id: String? = nil, indentLevel: Int, text: String, number: Int? = nil, checked: Bool? = nil) {
            self.id = id ?? "\(indentLevel)_\(number ?? -1)_\(text)"
            self.indentLevel = indentLevel
            self.text = text
            self.number = number
            self.checked = checked
        }
    }
    
    public var id: String {
        switch self {
        case .heading(let level, let text):
            return "h_\(level)_\(text.hashValue)"
        case .paragraph(let text):
            return "p_\(text.hashValue)"
        case .codeBlock(let lang, let code):
            return "code_\(lang)_\(code.hashValue)"
        case .bulletList(let items):
            return "bl_\(items.map(\.text).joined().hashValue)"
        case .numberedList(let items):
            return "nl_\(items.map(\.text).joined().hashValue)"
        case .blockquote(let text):
            return "bq_\(text.hashValue)"
        case .divider:
            return "div"
        case .table(let headers, let rows):
            return "tbl_\(headers.joined())_\(rows.count)"
        }
    }
}

private struct ConditionalTextSelectionModifier: ViewModifier {
    let enabled: Bool
    
    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.textSelection(.enabled)
        } else {
            content
        }
    }
}

private struct RenderedMarkdownBlockView: View, Equatable {
    let block: MarkdownBlock
    let isStreaming: Bool
    
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.block == rhs.block && lhs.isStreaming == rhs.isStreaming
    }
    
    var body: some View {
        switch block {
        case .heading(let level, let text):
            renderHeading(level: level, text: text)
        case .paragraph(let text):
            MarkdownContentView.renderInlineMarkdown(text)
                .font(.body)
                .foregroundColor(Color.themeText)
                .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        case .codeBlock(let lang, let code):
            CodeBlockCardView(language: lang, code: code, isStreaming: isStreaming)
        case .bulletList(let items):
            renderBulletList(items: items)
        case .numberedList(let items):
            renderNumberedList(items: items)
        case .blockquote(let text):
            MarkdownBlockquoteView(text: text, isStreaming: isStreaming)
        case .divider:
            Divider()
                .padding(.vertical, 4)
        case .table(let headers, let rows):
            MarkdownTableView(headers: headers, rows: rows, isStreaming: isStreaming)
        }
    }
    
    @ViewBuilder
    private func renderHeading(level: Int, text: String) -> some View {
        switch level {
        case 1:
            MarkdownContentView.renderInlineMarkdown(text)
                .font(.title2)
                .fontWeight(.bold)
                .foregroundColor(Color.themeText)
                .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        case 2:
            MarkdownContentView.renderInlineMarkdown(text)
                .font(.title3)
                .fontWeight(.bold)
                .foregroundColor(Color.themeText)
                .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        case 3:
            MarkdownContentView.renderInlineMarkdown(text)
                .font(.headline)
                .fontWeight(.bold)
                .foregroundColor(Color.themeText)
                .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        case 4:
            MarkdownContentView.renderInlineMarkdown(text)
                .font(.subheadline)
                .fontWeight(.bold)
                .foregroundColor(Color.themeText)
                .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 1)
        default:
            MarkdownContentView.renderInlineMarkdown(text)
                .font(.footnote)
                .fontWeight(.semibold)
                .foregroundColor(Color.themeText)
                .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    
    @ViewBuilder
    private func renderBulletList(items: [MarkdownBlock.ListItem]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let checked = item.checked {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .font(.system(size: 15))
                            .foregroundColor(checked ? Color.themeSecondaryText : Color.themeText)
                            .frame(width: 16, alignment: .center)
                    } else {
                        Text(item.indentLevel > 0 ? "◦" : "•")
                            .font(.system(size: item.indentLevel > 0 ? 12 : 14, weight: .bold))
                            .foregroundColor(Color.themeSecondaryText)
                            .frame(width: 12, alignment: .center)
                    }
                    
                    MarkdownContentView.renderInlineMarkdown(item.text)
                        .font(.body)
                        .foregroundColor(item.checked == true ? Color.themeSecondaryText : Color.themeText)
                        .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, CGFloat(item.indentLevel * 14))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    
    @ViewBuilder
    private func renderNumberedList(items: [MarkdownBlock.ListItem]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(items) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(item.number ?? 1).")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color.themeSecondaryText)
                        .frame(minWidth: 16, alignment: .trailing)
                    
                    MarkdownContentView.renderInlineMarkdown(item.text)
                        .font(.body)
                        .foregroundColor(Color.themeText)
                        .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, CGFloat(item.indentLevel * 14))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

public struct MarkdownContentView: View {
    public let content: String
    public let isUser: Bool
    public let isStreaming: Bool
    @State private var isExpanded = false
    
    private static let thinkTagRegex = try? NSRegularExpression(pattern: "(?i)<think>[\\s\\S]*?</think>")
    private static let thoughtTagRegex = try? NSRegularExpression(pattern: "(?i)<thought>[\\s\\S]*?</thought>")
    private static let codeBlockRegex = try? NSRegularExpression(pattern: "```([a-zA-Z0-9_#+.-]*)\\n?([\\s\\S]*?)(?:```|$)")
    private static let numberedListRegex = try? NSRegularExpression(pattern: "^(\\d+)\\.\\s+(.*)$")
    private static let htmlBreakRegex = try? NSRegularExpression(pattern: "<br\\s*/?>")
    private static let htmlStrongRegex = try? NSRegularExpression(pattern: "<strong>([\\s\\S]*?)</strong>")
    private static let htmlBoldRegex = try? NSRegularExpression(pattern: "<b>([\\s\\S]*?)</b>")
    private static let htmlEmRegex = try? NSRegularExpression(pattern: "<em>([\\s\\S]*?)</em>")
    private static let htmlItalicRegex = try? NSRegularExpression(pattern: "<i>([\\s\\S]*?)</i>")
    private static let htmlCodeRegex = try? NSRegularExpression(pattern: "<code>([\\s\\S]*?)</code>")
    private static let htmlParagraphRegex = try? NSRegularExpression(pattern: "<p>([\\s\\S]*?)</p>")
    private static let htmlAnyTagRegex = try? NSRegularExpression(pattern: "<[^>]+>")
    
    public init(content: String, isUser: Bool = false, isStreaming: Bool = false) {
        self.content = content
        self.isUser = isUser
        self.isStreaming = isStreaming
    }
    
    public var body: some View {
        if isUser {
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            let isLong = trimmed.count > 1500 || trimmed.components(separatedBy: "\n").count > 25
            
            if isLong {
                VStack(alignment: .leading, spacing: 8) {
                    let previewText: String = {
                        if isExpanded { return trimmed }
                        let lines = trimmed.components(separatedBy: "\n")
                        if lines.count > 15 {
                            return lines.prefix(15).joined(separator: "\n") + "\n..."
                        }
                        return String(trimmed.prefix(800)) + "..."
                    }()
                    
                    Text(previewText)
                        .font(.body)
                        .foregroundColor(.white)
                        .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                    
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isExpanded ? "Show Less" : "Show Full Content (\(trimmed.components(separatedBy: "\n").count) lines)")
                                .font(.caption)
                                .fontWeight(.semibold)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                        }
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.2)))
                    }
                }
            } else {
                Text(trimmed)
                    .font(.body)
                    .foregroundColor(.white)
                    .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            let blocks = Self.parseBlocks(content)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    RenderedMarkdownBlockView(block: block, isStreaming: isStreaming)
                        .equatable()
                }
            }
            .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    
    @ViewBuilder
    public static func renderInlineMarkdown(_ text: String, color: Color? = nil) -> some View {
        let cleaned = cleanHtmlAndEntities(text)
        if let attributed = parseInlineAttributed(cleaned) {
            Text(attributed)
                .foregroundColor(color ?? Color.themeText)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(LocalizedStringKey(cleaned))
                .foregroundColor(color ?? Color.themeText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Parses inline markdown, adding `~~strikethrough~~` support on top of
    /// Foundation's parser (which does not interpret `~~`). Segments between
    /// paired `~~` markers get a strikethrough attribute; an unmatched
    /// trailing marker is treated as literal text.
    static func parseInlineAttributed(_ text: String) -> AttributedString? {
        guard text.contains("~~") else {
            return try? AttributedString(
                markdown: text,
                options: AttributedString.MarkdownParsingOptions(
                    allowsExtendedAttributes: true,
                    interpretedSyntax: .inlineOnlyPreservingWhitespace
                )
            )
        }
        let segments = text.components(separatedBy: "~~")
        var result = AttributedString()
        for (index, segment) in segments.enumerated() {
            let isStrikethrough = index % 2 == 1 && index < segments.count - 1
            // Restore the delimiter before an unmatched trailing segment so
            // a lone `~~` renders literally instead of vanishing.
            let isUnmatchedTrailing = index % 2 == 1 && index == segments.count - 1
            let partText = isUnmatchedTrailing ? "~~" + segment : segment
            var part = (try? AttributedString(
                markdown: partText,
                options: AttributedString.MarkdownParsingOptions(
                    allowsExtendedAttributes: true,
                    interpretedSyntax: .inlineOnlyPreservingWhitespace
                )
            )) ?? AttributedString(partText)
            if isStrikethrough {
                part.strikethroughStyle = .single
            }
            result.append(part)
        }
        return result
    }
    
    private static func replacingRegex(_ regex: NSRegularExpression?, in text: String, with template: String) -> String {
        guard let regex else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
    
    public static func parseBlocks(_ text: String) -> [MarkdownBlock] {
        var cleanText = text
        // Strip thinking/reasoning tags if present
        if cleanText.contains("<") {
            cleanText = replacingRegex(thinkTagRegex, in: cleanText, with: "")
            cleanText = replacingRegex(thoughtTagRegex, in: cleanText, with: "")
        }
        cleanText = cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard !cleanText.isEmpty else { return [] }
        
        var blocks: [MarkdownBlock] = []
        guard let regex = codeBlockRegex else {
            return parseTextBlocks(cleanText)
        }
        
        let nsString = cleanText as NSString
        let matches = regex.matches(in: cleanText, options: [], range: NSRange(location: 0, length: nsString.length))
        
        var lastIndex = 0
        for match in matches {
            let matchRange = match.range
            if matchRange.location > lastIndex {
                let textChunk = nsString.substring(with: NSRange(location: lastIndex, length: matchRange.location - lastIndex))
                let textBlocks = parseTextBlocks(textChunk)
                blocks.append(contentsOf: textBlocks)
            }
            
            let langRange = match.range(at: 1)
            let codeRange = match.range(at: 2)
            
            let lang = langRange.location != NSNotFound ? nsString.substring(with: langRange) : ""
            let code = codeRange.location != NSNotFound ? nsString.substring(with: codeRange) : ""
            
            if matchRange.length > 3 {
                blocks.append(.codeBlock(language: lang.isEmpty ? "code" : lang.trimmingCharacters(in: .whitespaces), code: code.trimmingCharacters(in: .newlines)))
            }
            lastIndex = matchRange.location + matchRange.length
        }
        
        if lastIndex < nsString.length {
            let remaining = nsString.substring(from: lastIndex)
            let textBlocks = parseTextBlocks(remaining)
            blocks.append(contentsOf: textBlocks)
        }
        
        if blocks.isEmpty && !cleanText.isEmpty {
            return [.paragraph(text: cleanText)]
        }
        
        return blocks
    }
    
    private static func parseTextBlocks(_ text: String) -> [MarkdownBlock] {
        let lines = text.components(separatedBy: .newlines)
        var blocks: [MarkdownBlock] = []
        
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            
            if trimmed.isEmpty {
                i += 1
                continue
            }
            
            // 1. Horizontal Rule (---, ***, ___)
            if trimmed.count >= 3 && (trimmed.allSatisfy({ $0 == "-" }) || trimmed.allSatisfy({ $0 == "*" }) || trimmed.allSatisfy({ $0 == "_" })) {
                blocks.append(.divider)
                i += 1
                continue
            }
            
            // 2. Headings (# H1, ## H2, etc.)
            if let headingMatch = parseHeading(line) {
                blocks.append(headingMatch)
                i += 1
                continue
            }
            
            // 3. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let currLine = lines[i]
                    let currTrimmed = currLine.trimmingCharacters(in: .whitespaces)
                    if currTrimmed.hasPrefix(">") {
                        let stripped = currTrimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                        quoteLines.append(String(stripped))
                        i += 1
                    } else if !currTrimmed.isEmpty && !quoteLines.isEmpty && !isSpecialBlockStart(currLine, nextIndex: i, allLines: lines) {
                        quoteLines.append(currTrimmed)
                        i += 1
                    } else {
                        break
                    }
                }
                let quoteText = quoteLines.joined(separator: "\n")
                if !quoteText.isEmpty {
                    blocks.append(.blockquote(text: quoteText))
                }
                continue
            }
            
            // 4. Markdown Table (| col1 | col2 |)
            if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") && i + 1 < lines.count {
                let nextTrimmed = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if isTableDivider(nextTrimmed) {
                    let headerCells = parseTableRow(trimmed)
                    var tableRows: [[String]] = []
                    i += 2
                    
                    while i < lines.count {
                        let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                        if rowTrimmed.hasPrefix("|") && rowTrimmed.hasSuffix("|") {
                            let cells = parseTableRow(rowTrimmed)
                            tableRows.append(cells)
                            i += 1
                        } else {
                            break
                        }
                    }
                    blocks.append(.table(headers: headerCells, rows: tableRows))
                    continue
                }
            }
            
            // 5. Bullet List (- item, * item, + item)
            if let bulletItem = parseBulletListItem(line, itemIndex: 0) {
                var items: [MarkdownBlock.ListItem] = [bulletItem]
                i += 1
                while i < lines.count {
                    let currLine = lines[i]
                    let currTrimmed = currLine.trimmingCharacters(in: .whitespaces)
                    if currTrimmed.isEmpty {
                        if i + 1 < lines.count && parseBulletListItem(lines[i + 1], itemIndex: items.count) != nil {
                            i += 1
                            continue
                        } else {
                            i += 1
                            break
                        }
                    }
                    if let nextItem = parseBulletListItem(currLine, itemIndex: items.count) {
                        items.append(nextItem)
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.bulletList(items: items))
                continue
            }
            
            // 6. Numbered List (1. item, 2. item)
            if let numberedItem = parseNumberedListItem(line, itemIndex: 0) {
                var items: [MarkdownBlock.ListItem] = [numberedItem]
                i += 1
                while i < lines.count {
                    let currLine = lines[i]
                    let currTrimmed = currLine.trimmingCharacters(in: .whitespaces)
                    if currTrimmed.isEmpty {
                        if i + 1 < lines.count && parseNumberedListItem(lines[i + 1], itemIndex: items.count) != nil {
                            i += 1
                            continue
                        } else {
                            i += 1
                            break
                        }
                    }
                    if let nextItem = parseNumberedListItem(currLine, itemIndex: items.count) {
                        items.append(nextItem)
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.numberedList(items: items))
                continue
            }
            
            // 7. Regular Paragraph
            var paragraphLines: [String] = [line]
            i += 1
            while i < lines.count {
                let nextLine = lines[i]
                let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty || isSpecialBlockStart(nextLine, nextIndex: i, allLines: lines) {
                    break
                }
                paragraphLines.append(nextLine)
                i += 1
            }
            let paragraphText = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !paragraphText.isEmpty {
                blocks.append(.paragraph(text: paragraphText))
            }
        }
        
        return blocks
    }
    
    private static func parseHeading(_ line: String) -> MarkdownBlock? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#") else { return nil }
        
        var level = 0
        for char in trimmed {
            if char == "#" {
                level += 1
            } else {
                break
            }
        }
        guard level >= 1 && level <= 6 else { return nil }
        
        let afterHash = trimmed.dropFirst(level)
        guard afterHash.hasPrefix(" ") || afterHash.isEmpty else { return nil }
        let headingText = afterHash.trimmingCharacters(in: .whitespaces)
        return .heading(level: level, text: headingText)
    }
    
    private static func parseBulletListItem(_ line: String, itemIndex: Int = 0) -> MarkdownBlock.ListItem? {
        var indent = 0
        for char in line {
            if char == " " {
                indent += 1
            } else if char == "\t" {
                indent += 4
            } else {
                break
            }
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") else {
            return nil
        }
        let indentLevel = indent / 2
        var text = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        // Task list: `- [ ]` / `- [x]` / `- [X]`.
        var checked: Bool? = nil
        if text.hasPrefix("[ ] ") || text.hasPrefix("[ ]") {
            checked = false
            text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        } else if text.hasPrefix("[x] ") || text.hasPrefix("[x]") || text.hasPrefix("[X] ") || text.hasPrefix("[X]") {
            checked = true
            text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }
        return MarkdownBlock.ListItem(id: "li_\(itemIndex)_\(indentLevel)_-1", indentLevel: indentLevel, text: text, number: nil, checked: checked)
    }
    
    private static func parseNumberedListItem(_ line: String, itemIndex: Int = 0) -> MarkdownBlock.ListItem? {
        var indent = 0
        for char in line {
            if char == " " {
                indent += 1
            } else if char == "\t" {
                indent += 4
            } else {
                break
            }
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let regex = numberedListRegex,
              let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) else {
            return nil
        }
        let nsString = trimmed as NSString
        let numStr = nsString.substring(with: match.range(at: 1))
        let textStr = nsString.substring(with: match.range(at: 2))
        let number = Int(numStr) ?? 1
        let indentLevel = indent / 2
        return MarkdownBlock.ListItem(id: "li_\(itemIndex)_\(indentLevel)_\(number)", indentLevel: indentLevel, text: textStr, number: number)
    }
    
    private static func isTableDivider(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("|") && trimmed.hasSuffix("|") else { return false }
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: true)
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { part in
            let partTrimmed = part.trimmingCharacters(in: .whitespaces)
            return partTrimmed.allSatisfy({ $0 == "-" || $0 == ":" }) && partTrimmed.contains("-")
        }
    }
    
    private static func parseTableRow(_ line: String) -> [String] {
        var content = line.trimmingCharacters(in: .whitespaces)
        if content.hasPrefix("|") { content.removeFirst() }
        if content.hasSuffix("|") { content.removeLast() }
        return content.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    
    private static func isSpecialBlockStart(_ line: String, nextIndex: Int, allLines: [String]) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return true }
        if trimmed.hasPrefix("#") && parseHeading(line) != nil { return true }
        if trimmed.hasPrefix(">") { return true }
        if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") && nextIndex + 1 < allLines.count && isTableDivider(allLines[nextIndex + 1]) { return true }
        if parseBulletListItem(line) != nil { return true }
        if parseNumberedListItem(line) != nil { return true }
        if trimmed.count >= 3 && (trimmed.allSatisfy({ $0 == "-" }) || trimmed.allSatisfy({ $0 == "*" }) || trimmed.allSatisfy({ $0 == "_" })) { return true }
        return false
    }
    
    public static func cleanHtmlAndEntities(_ text: String) -> String {
        guard text.contains("<") || text.contains("&") else { return text }
        var result = text
        if result.contains("<") {
            result = replacingRegex(htmlBreakRegex, in: result, with: "\n")
            result = replacingRegex(htmlStrongRegex, in: result, with: "**$1**")
            result = replacingRegex(htmlBoldRegex, in: result, with: "**$1**")
            result = replacingRegex(htmlEmRegex, in: result, with: "*$1*")
            result = replacingRegex(htmlItalicRegex, in: result, with: "*$1*")
            result = replacingRegex(htmlCodeRegex, in: result, with: "`$1`")
            result = replacingRegex(htmlParagraphRegex, in: result, with: "$1\n\n")
            result = replacingRegex(htmlAnyTagRegex, in: result, with: "")
        }
        if result.contains("&") {
            result = result.replacingOccurrences(of: "&quot;", with: "\"")
            result = result.replacingOccurrences(of: "&apos;", with: "'")
            result = result.replacingOccurrences(of: "&#39;", with: "'")
            result = result.replacingOccurrences(of: "&lt;", with: "<")
            result = result.replacingOccurrences(of: "&gt;", with: ">")
            result = result.replacingOccurrences(of: "&amp;", with: "&")
            result = result.replacingOccurrences(of: "&nbsp;", with: " ")
        }
        return result
    }
}

public struct MarkdownBlockquoteView: View {
    public let text: String
    public let isStreaming: Bool
    
    public init(text: String, isStreaming: Bool = false) {
        self.text = text
        self.isStreaming = isStreaming
    }
    
    public var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.blue.opacity(0.8))
                .frame(width: 3.5)
            
            MarkdownContentView.renderInlineMarkdown(text)
                .font(.body)
                .italic()
                .foregroundColor(Color.themeSecondaryText)
                .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(0.03))
        )
    }
}

public struct MarkdownTableView: View {
    public let headers: [String]
    public let rows: [[String]]
    public let isStreaming: Bool
    @ObservedObject private var connection = ConnectionManager.shared
    
    public init(headers: [String], rows: [[String]], isStreaming: Bool = false) {
        self.headers = headers
        self.rows = rows
        self.isStreaming = isStreaming
    }
    
    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                // Header Row
                HStack(spacing: 0) {
                    ForEach(Array(headers.enumerated()), id: \.offset) { index, header in
                        Text(header)
                            .font(.subheadline)
                            .fontWeight(.bold)
                            .foregroundColor(Color.themeText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(minWidth: 80, alignment: .leading)
                        
                        if index < headers.count - 1 {
                            Divider()
                                .frame(height: 24)
                        }
                    }
                }
                .background(Color.primary.opacity(0.06))
                
                Divider()
                
                // Body Rows
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    HStack(spacing: 0) {
                        ForEach(0..<headers.count, id: \.self) { colIndex in
                            let cellText = colIndex < row.count ? row[colIndex] : ""
                            MarkdownContentView.renderInlineMarkdown(cellText)
                                .font(.footnote)
                                .foregroundColor(Color.themeText)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(minWidth: 80, alignment: .leading)
                            
                            if colIndex < headers.count - 1 {
                                Divider()
                                    .frame(height: 20)
                            }
                        }
                    }
                    .background(rowIndex % 2 == 1 ? Color.primary.opacity(0.02) : Color.clear)
                    
                    if rowIndex < rows.count - 1 {
                        Divider()
                    }
                }
            }
            .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
            .background(connection.appTheme == "warm_navy" ? Color.themeSurfaceVariant : Color(UIColor.secondarySystemBackground).opacity(0.5))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
    }
}

public struct CodeBlockCardView: View {
    public let language: String
    public let code: String
    public let isStreaming: Bool
    @State private var isCopied = false
    @ObservedObject private var connection = ConnectionManager.shared
    
    public init(language: String, code: String, isStreaming: Bool = false) {
        self.language = language
        self.code = code
        self.isStreaming = isStreaming
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header Bar
            HStack {
                Text(language.uppercased())
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.themeSecondaryText)
                
                Spacer()
                
                Button {
                    UIPasteboard.general.string = code
                    withAnimation {
                        isCopied = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        withAnimation {
                            isCopied = false
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11))
                        Text(isCopied ? "Copied" : "Copy")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(isCopied ? .green : Color.themeSecondaryText)
                }
                .glassButtonStyle()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.04))
            
            Divider()
            
            // Code Content
            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(Color.themeText)
                    .padding(12)
                    .modifier(ConditionalTextSelectionModifier(enabled: !isStreaming))
            }
        }
        .liquidGlass(cornerRadius: 12)
    }
}
