import XCTest
@testable import HomeAI

final class DiagnosticDataProcessorTests: XCTestCase {
    
    let sampleCSV = """
    "Device ID","Sun City Center","",""
    "Export Time","10/14/2026 6:18:23 PM","",
    "Sample Frequency","1 MIN","",
    "Start Time","10/13/2026 12:00:00 AM","",
    "End Time","10/14/2026 6:17:43 PM","",
    "Temperature Units","°F","",
    "Leaf Temperature Offset","-2","",
    "","","",
    "Time","Temperature","Relative Humidity","VPD"
    "","","",""
    "10/13/2026 12:00 AM","72.88","64.78","0.80"
    "","","",""
    "10/13/2026 12:01 AM","72.27","65.32","0.77"
    "","","",""
    "10/13/2026 12:02 AM","71.78","65.51","0.75"
    "","","",""
    "10/13/2026 12:03 AM","71.46","64.75","0.77"
    """
    
    func testCleanCSVEliminatesEmptyRows() {
        let cleaned = DiagnosticDataProcessor.cleanCSV(text: sampleCSV)
        let lines = cleaned.components(separatedBy: "\n")
        
        // Ensure no line consists of only empty quotes/commas
        for line in lines {
            let stripped = line.replacingOccurrences(of: "\"", with: "")
                .replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertFalse(stripped.isEmpty, "Line should not be empty: \(line)")
        }
        
        // Should contain the metadata and data rows
        XCTAssertTrue(cleaned.contains("\"Device ID\",\"Sun City Center\""))
        XCTAssertTrue(cleaned.contains("\"Time\",\"Temperature\",\"Relative Humidity\",\"VPD\""))
        XCTAssertTrue(cleaned.contains("\"10/13/2026 12:00 AM\",\"72.88\",\"64.78\",\"0.80\""))
        XCTAssertTrue(cleaned.contains("\"10/13/2026 12:03 AM\",\"71.46\",\"64.75\",\"0.77\""))
    }
    
    func testIsTabularOrCSV() {
        XCTAssertTrue(DiagnosticDataProcessor.isTabularOrCSV(text: sampleCSV))
        XCTAssertTrue(DiagnosticDataProcessor.isTabularOrCSV(text: "col1,col2,col3\nval1,val2,val3\nval4,val5,val6"))
        XCTAssertFalse(DiagnosticDataProcessor.isTabularOrCSV(text: "Hello, this is just a normal sentence."))
    }
    
    func testShouldAttachAsDocument() {
        // Small text should not attach
        XCTAssertFalse(DiagnosticDataProcessor.shouldAttachAsDocument(text: "Hello world"))
        
        // Large CSV or multiple lines of CSV should attach
        XCTAssertTrue(DiagnosticDataProcessor.shouldAttachAsDocument(text: sampleCSV))
        
        // Very long message should attach
        let longText = String(repeating: "Large block of diagnostic logs. ", count: 60)
        XCTAssertTrue(DiagnosticDataProcessor.shouldAttachAsDocument(text: longText))
    }
    
    func testSuggestedFileName() {
        XCTAssertEqual(DiagnosticDataProcessor.suggestedFileName(for: sampleCSV), "device_diagnostics.csv")
        XCTAssertEqual(DiagnosticDataProcessor.suggestedFileName(for: "{\"key\": \"value\"}"), "diagnostic_data.json")
        XCTAssertEqual(DiagnosticDataProcessor.suggestedFileName(for: "Error in line 40: Fatal exception"), "diagnostic_log.txt")
    }
    
    func testCompactDiagnosticDataDownsamplesWithinBudget() {
        // Build a simulated large dataset with 500 rows
        var largeCSV = """
        "Device ID","Sun City Center","",""
        "Time","Temperature","Relative Humidity","VPD"
        """
        for i in 0..<500 {
            largeCSV += "\n\"10/13/2026 12:\(String(format: "%02d", i % 60)) AM\",\"72.50\",\"64.00\",\"0.78\""
            largeCSV += "\n\"\",\"\",\"\",\"\""
        }
        
        // Compact with small token budget (e.g. 100 tokens ≈ 400 chars)
        let compacted = DiagnosticDataProcessor.compactDiagnosticData(text: largeCSV, maxTokenBudget: 250)
        
        // Header must be preserved
        XCTAssertTrue(compacted.contains("\"Device ID\",\"Sun City Center\""))
        XCTAssertTrue(compacted.contains("\"Time\",\"Temperature\",\"Relative Humidity\",\"VPD\""))
        
        // Downsampling note should be present
        XCTAssertTrue(compacted.contains("[Note: Diagnostic time-series data downsampled"))
        
        // Total character count should fit budget
        XCTAssertLessThanOrEqual(compacted.count, 250 * 4 + 500)
    }
}
