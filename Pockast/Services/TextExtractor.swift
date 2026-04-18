//
//  TextExtractor.swift
//  Pockast
//
//  Fetches a URL and returns clean readable plain text suitable for TTS.
//  Strips noise tags on the raw HTML with regex, then uses NSAttributedString
//  (HTML document type, on the main thread) to render the remainder to text.
//

import Foundation

struct ExtractedContent {
    let title: String
    let body: String       // cleaned plain text, ready for TTS
    let wordCount: Int
}

enum TextExtractorError: Error, LocalizedError {
    case networkTimeout
    case emptyBody           // raw HTML fetched but no readable text found
    case javascriptRendered  // HTML body < 200 chars — page likely needs JS
    case invalidURL
    case httpError(Int)

    var errorDescription: String? {
        switch self {
        case .networkTimeout:
            return "The request timed out. Please check your connection and try again."
        case .emptyBody:
            return "No readable text was found on this page."
        case .javascriptRendered:
            return "This page requires JavaScript to load. Please copy the article text and paste it directly."
        case .invalidURL:
            return "That doesn't look like a valid URL."
        case .httpError(let code):
            return "The server returned an error (HTTP \(code))."
        }
    }
}

actor TextExtractor {

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
                        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 "
                        + "Mobile/15E148 Safari/604.1",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Wrap raw user-pasted text into an ExtractedContent (no network).
    func wrap(plainText: String) -> ExtractedContent {
        let trimmed = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = Self.countWords(trimmed)
        let title = Self.deriveTitle(from: trimmed)
        return ExtractedContent(title: title, body: trimmed, wordCount: words)
    }

    func extract(from url: URL) async throws -> ExtractedContent {
        let request = URLRequest(url: url)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw TextExtractorError.networkTimeout
        } catch {
            throw error
        }

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw TextExtractorError.httpError(http.statusCode)
        }

        // Detect charset — default to UTF-8 but fall back to Latin-1 if UTF-8 decode fails.
        let encoding = Self.detectEncoding(from: response, data: data)
        guard var html = String(data: data, encoding: encoding)
                      ?? String(data: data, encoding: .isoLatin1) else {
            throw TextExtractorError.emptyBody
        }

        // Grab <title> from the RAW HTML before we strip anything.
        let rawTitle = Self.extractTitle(fromHTML: html)

        // Strip noise tags on the raw HTML with regex.
        html = Self.stripNoiseTags(html)

        // Parse the cleaned HTML with NSAttributedString on the main thread.
        let cleanedData = Data(html.utf8)
        let bodyString: String = try await MainActor.run {
            do {
                let attributed = try NSAttributedString(
                    data: cleanedData,
                    options: [
                        .documentType: NSAttributedString.DocumentType.html,
                        .characterEncoding: NSUTF8StringEncoding
                    ],
                    documentAttributes: nil
                )
                return attributed.string
            } catch {
                return ""
            }
        }

        // Collapse excessive whitespace.
        var body = bodyString.replacingOccurrences(
            of: "\n{3,}",
            with: "\n\n",
            options: .regularExpression
        )
        body = body.replacingOccurrences(
            of: "[ \\t]{2,}",
            with: " ",
            options: .regularExpression
        )
        body = body.trimmingCharacters(in: .whitespacesAndNewlines)

        if body.count < 200 {
            throw TextExtractorError.javascriptRendered
        }

        let title = rawTitle?.isEmpty == false
            ? rawTitle!
            : Self.deriveTitle(from: body, fallback: url.host ?? "Article")

        let wordCount = Self.countWords(body)

        return ExtractedContent(title: title, body: body, wordCount: wordCount)
    }

    // MARK: - Helpers

    /// Strips `<script>`, `<style>`, `<nav>`, `<header>`, `<footer>`, `<aside>`
    /// blocks from a raw HTML string using a case-insensitive, multi-line regex.
    static func stripNoiseTags(_ html: String) -> String {
        let tags = ["script", "style", "nav", "header", "footer", "aside", "form", "noscript"]
        var result = html
        for tag in tags {
            // [\s\S] matches any char including newlines. Non-greedy.
            let pattern = "<\(tag)\\b[^>]*>[\\s\\S]*?</\(tag)>"
            result = result.replacingOccurrences(
                of: pattern,
                with: " ",
                options: [.regularExpression, .caseInsensitive]
            )
        }
        // Also strip HTML comments.
        result = result.replacingOccurrences(
            of: "<!--[\\s\\S]*?-->",
            with: " ",
            options: .regularExpression
        )
        return result
    }

    static func extractTitle(fromHTML html: String) -> String? {
        let pattern = "<title[^>]*>([\\s\\S]*?)</title>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              match.numberOfRanges >= 2,
              let titleRange = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let raw = String(html[titleRange])
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Decode a few common HTML entities.
        return raw
            .replacingOccurrences(of: "&amp;",  with: "&")
            .replacingOccurrences(of: "&lt;",   with: "<")
            .replacingOccurrences(of: "&gt;",   with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;",  with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    static func countWords(_ text: String) -> Int {
        let parts = text.split(whereSeparator: { $0.isWhitespace })
        return parts.count
    }

    private static func deriveTitle(from body: String, fallback: String = "Untitled") -> String {
        let firstLine = body
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return fallback }
        return String(trimmed.prefix(80))
    }

    private static func detectEncoding(from response: URLResponse, data: Data) -> String.Encoding {
        if let http = response as? HTTPURLResponse,
           let contentType = http.value(forHTTPHeaderField: "Content-Type"),
           let charsetRange = contentType.range(of: "charset=", options: .caseInsensitive) {
            let charset = contentType[charsetRange.upperBound...]
                .split(separator: ";").first
                .map(String.init)?
                .trimmingCharacters(in: .whitespaces)
                .lowercased() ?? "utf-8"
            switch charset {
            case "utf-8", "utf8":       return .utf8
            case "iso-8859-1", "latin1": return .isoLatin1
            case "windows-1252":         return .windowsCP1252
            default:                      return .utf8
            }
        }
        // Peek at first 2KB for a <meta charset=...> hint.
        let prefix = data.prefix(2048)
        if let header = String(data: prefix, encoding: .isoLatin1),
           let range = header.range(of: "charset=", options: .caseInsensitive) {
            let tail = header[range.upperBound...]
            let value = tail.prefix { $0.isLetter || $0.isNumber || $0 == "-" }
            if value.lowercased().contains("8859-1") { return .isoLatin1 }
        }
        return .utf8
    }
}
