import Foundation

enum DocxExtractor {

    struct Result {
        let title: String
        let body: String
    }

    /// Extract plain text from a .docx (Office Open XML) file's raw Data.
    /// Returns nil if the file is unreadable or contains no text.
    static func extract(from data: Data) -> Result? {
        let zip = ZipReader(data: data)

        guard let xmlData = zip.extract(filename: "word/document.xml"),
              let xml = String(data: xmlData, encoding: .utf8) else { return nil }

        let body = parseWordXML(xml)
        guard !body.isEmpty else { return nil }

        var title = ""
        if let coreData = zip.extract(filename: "docProps/core.xml"),
           let coreXML = String(data: coreData, encoding: .utf8) {
            title = extractCoreTitle(from: coreXML)
        }

        return Result(title: title, body: body)
    }

    // MARK: - Private

    /// Pull the <dc:title> value from docProps/core.xml.
    private static func extractCoreTitle(from xml: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<dc:title>([^<]+)</dc:title>"#),
              let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              let range = Range(match.range(at: 1), in: xml) else { return "" }
        return String(xml[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Single-pass parser: collects <w:t> text and emits "\n" at </w:p> boundaries.
    private static func parseWordXML(_ xml: String) -> String {
        var result = ""
        var i = xml.startIndex

        while i < xml.endIndex {
            guard xml[i] == "<" else { i = xml.index(after: i); continue }

            guard let closeAngle = xml[i...].firstIndex(of: ">") else { break }
            let tag = String(xml[xml.index(after: i) ..< closeAngle])

            if tag == "/w:p" || tag.hasPrefix("/w:p ") {
                result += "\n"
                i = xml.index(after: closeAngle)
            } else if tag.hasPrefix("w:t") &&
                      !tag.hasPrefix("w:tbl") &&
                      !tag.hasPrefix("w:tr") &&
                      !tag.hasPrefix("w:tc") {
                // Capture text content until closing </w:t>
                let afterTag = xml.index(after: closeAngle)
                if let closeRange = xml[afterTag...].range(of: "</w:t>") {
                    result += String(xml[afterTag ..< closeRange.lowerBound])
                    i = closeRange.upperBound
                } else {
                    i = afterTag
                }
            } else {
                i = xml.index(after: closeAngle)
            }
        }

        // Collapse runs of blank lines
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
