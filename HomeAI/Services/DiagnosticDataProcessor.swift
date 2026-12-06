import Foundation

public struct DiagnosticDataProcessor {
    
    /// Cleans CSV or tabular string data by removing completely empty rows,
    /// empty delimiter lines (e.g. `""`, `"","","",""`, `,"","",`), and normalizing line breaks.
    public static func cleanCSV(text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var cleanedLines: [String] = []
        
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            
            // Check if the line contains only empty quotes, commas, spaces, or tabs (e.g. `"","","",""` or `,"","",`)
            let stripped = trimmed.replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: "'", with: "")
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "\t", with: "")
                .replacingOccurrences(of: ";", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            
            if stripped.isEmpty {
                // This line was purely empty delimiters/quotes
                continue
            }
            
            cleanedLines.append(trimmed)
        }
        
        return cleanedLines.joined(separator: "\n")
    }
    
    /// Detects whether text represents CSV or tabular structured data.
    public static func isTabularOrCSV(text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        
        guard lines.count >= 2 else { return false }
        
        let sample = lines.prefix(15)
        var delimiterMatches = 0
        for line in sample {
            if line.contains("\",\"") || line.contains("\", \"") || line.contains("\t") || (line.filter { $0 == "," }.count >= 2) {
                delimiterMatches += 1
            }
        }
        
        return delimiterMatches >= max(2, sample.count / 2)
    }
    
    /// Determines whether pasted or entered text should be automatically attached as a document
    /// rather than dumped directly into the text view.
    public static func shouldAttachAsDocument(text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.components(separatedBy: .newlines)
        
        // If it's CSV or tabular data with at least 5 lines or > 500 characters
        if isTabularOrCSV(text: trimmed) && (lines.count >= 5 || trimmed.count > 500) {
            return true
        }
        
        // Or if it's generally large content (e.g. > 1,500 characters or > 25 lines)
        if trimmed.count > 1500 || lines.count > 25 {
            return true
        }
        
        return false
    }
    
    /// Suggests a descriptive filename for pasted text.
    public static func suggestedFileName(for text: String) -> String {
        let lower = text.lowercased()
        if isTabularOrCSV(text: text) {
            if lower.contains("device id") || lower.contains("vpd") || lower.contains("temperature") || lower.contains("humidity") {
                return "device_diagnostics.csv"
            }
            return "diagnostic_data.csv"
        }
        if lower.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") && lower.contains("}") {
            return "diagnostic_data.json"
        }
        if lower.contains("log") || lower.contains("error") || lower.contains("exception") {
            return "diagnostic_log.txt"
        }
        return "pasted_content.txt"
    }
    
    /// Intelligently downsamples / compacts diagnostic time-series data to guarantee it fits
    /// comfortably within the target token budget, while preserving timeline coverage and headers.
    public static func compactDiagnosticData(text: String, maxTokenBudget: Int = 4000) -> String {
        let cleaned = cleanCSV(text: text)
        // Tabular numeric/timestamp data in modern tokenizers (e.g. Qwen/Llama) averages ~1.15 characters per token
        let maxCharBudget = max(600, Int(Double(maxTokenBudget) * 1.15))
        
        if cleaned.count <= maxCharBudget {
            return cleaned
        }
        
        let lines = cleaned.components(separatedBy: "\n")
        guard lines.count > 20 else {
            // Not enough lines to downsample, just truncate if necessary
            return String(cleaned.prefix(maxCharBudget))
        }
        
        // Separate metadata/header lines from time-series data rows
        var headerLines: [String] = []
        var dataRows: [String] = []
        var foundDataHeader = false
        
        for line in lines {
            let lower = line.lowercased()
            if !foundDataHeader {
                headerLines.append(line)
                // Check if this line looks like the column headers for time series
                if (lower.contains("time") && (lower.contains("temp") || lower.contains("humidity") || lower.contains("vpd") || lower.contains("value"))) ||
                   (lower.contains("timestamp") || lower.contains("date")) {
                    foundDataHeader = true
                }
            } else {
                dataRows.append(line)
            }
        }
        
        // If we didn't find an explicit data header row, treat first few rows as headers if they are non-numeric
        if !foundDataHeader {
            headerLines = Array(lines.prefix(min(10, lines.count / 4)))
            dataRows = Array(lines.dropFirst(headerLines.count))
        }
        
        guard !dataRows.isEmpty else {
            return String(cleaned.prefix(maxCharBudget))
        }
        
        let headerLength = headerLines.joined(separator: "\n").count
        let availableCharBudget = max(500, maxCharBudget - headerLength - 200)
        let averageRowLength = max(20, dataRows.map(\.count).reduce(0, +) / dataRows.count)
        let targetRowCount = max(10, min(dataRows.count, availableCharBudget / averageRowLength))
        
        if dataRows.count <= targetRowCount && cleaned.count <= maxCharBudget {
            return cleaned
        }
        
        let step = Double(dataRows.count - 1) / Double(targetRowCount - 1)
        var sampledRows: [String] = []
        var currentIndex: Double = 0.0
        
        while Int(currentIndex) < dataRows.count && sampledRows.count < targetRowCount {
            let idx = min(Int(currentIndex.rounded()), dataRows.count - 1)
            sampledRows.append(dataRows[idx])
            currentIndex += step
        }
        
        // Ensure last row is always included for accurate end time
        if let lastRow = dataRows.last, sampledRows.last != lastRow {
            if sampledRows.count >= targetRowCount {
                sampledRows.removeLast()
            }
            sampledRows.append(lastRow)
        }
        
        let note = "[Note: Diagnostic time-series data downsampled from \(dataRows.count) readings to \(sampledRows.count) readings to fit context window while preserving full timeline range and trend accuracy]"
        
        var resultLines: [String] = []
        resultLines.append(contentsOf: headerLines)
        resultLines.append(note)
        resultLines.append(contentsOf: sampledRows)
        
        var result = resultLines.joined(separator: "\n")
        
        // Secondary safeguard: if result still exceeds maxCharBudget, prune sampled rows until within budget
        while result.count > maxCharBudget && sampledRows.count > 10 {
            sampledRows = sampledRows.enumerated().compactMap { $0.offset % 2 == 0 ? $0.element : nil }
            let updatedNote = "[Note: Diagnostic time-series data downsampled from \(dataRows.count) readings to \(sampledRows.count) readings to fit context window while preserving full timeline range and trend accuracy]"
            result = (headerLines + [updatedNote] + sampledRows).joined(separator: "\n")
        }
        
        return result
    }
    
    /// Processes content for chat completion, cleaning and compacting if it contains tabular/diagnostic data
    /// or exceeds the specified token budget.
    public static func processContent(_ text: String, maxTokenBudget: Int = 4000) -> String {
        if isTabularOrCSV(text: text) || (text.count > 1500 && text.contains("\n")) {
            return compactDiagnosticData(text: text, maxTokenBudget: maxTokenBudget)
        }
        
        // For non-tabular text, guarantee it stays within character budget
        let maxChars = max(500, Int(Double(maxTokenBudget) * 3.0))
        if text.count > maxChars {
            let note = "\n\n[Content truncated to fit token budget (\(text.count) chars -> \(maxChars) chars)]"
            let prefixLength = max(100, maxChars - note.count)
            return String(text.prefix(prefixLength)) + note
        }
        
        return text
    }
}
