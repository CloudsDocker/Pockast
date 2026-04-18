//
//  LocalStorage.swift
//  Pockast
//
//  Saves generated .m4a files to the app's Documents directory.
//  No iCloud, no App Groups — files live in the app sandbox and show up in the
//  iOS Files app because Info.plist has UIFileSharingEnabled = YES and
//  LSSupportsOpeningDocumentsInPlace = YES.
//

import Foundation

struct AudioFile: Identifiable, Hashable {
    let id: UUID
    let title: String
    let url: URL
    let createdAt: Date
    let fileSizeBytes: Int
}

enum LocalStorageError: Error, LocalizedError {
    case directoryCreationFailed(String)
    case fileNotFound(URL)

    var errorDescription: String? {
        switch self {
        case .directoryCreationFailed(let msg): return "Could not create Pockast folder: \(msg)"
        case .fileNotFound(let url):            return "File not found: \(url.lastPathComponent)"
        }
    }
}

enum LocalStorage {

    /// ~/Documents/Pockast/
    static var pockastDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Pockast", isDirectory: true)
    }

    /// Path for the persisted jobs list JSON.
    static var jobsJSONURL: URL {
        pockastDirectory.appendingPathComponent("jobs.json")
    }

    // MARK: - Directory

    /// Ensures the Pockast directory exists. Idempotent.
    @discardableResult
    static func ensureDirectory() throws -> URL {
        let dir = pockastDirectory
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                throw LocalStorageError.directoryCreationFailed(error.localizedDescription)
            }
        }
        return dir
    }

    // MARK: - Filename sanitization

    /// `[^a-zA-Z0-9\u4e00-\u9fff]` → `-`, collapse repeats, trim, cap at 50.
    static func sanitize(title: String) -> String {
        // Allow ASCII alphanumerics plus CJK unified ideographs. Everything else becomes "-".
        let scalars = title.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            let isAscii = (v >= 0x30 && v <= 0x39)   // 0-9
                       || (v >= 0x41 && v <= 0x5A)   // A-Z
                       || (v >= 0x61 && v <= 0x7A)   // a-z
            let isCJK   = (v >= 0x4E00 && v <= 0x9FFF)
            return (isAscii || isCJK) ? Character(scalar) : "-"
        }
        var sanitized = String(scalars)

        // Collapse runs of "-"
        while sanitized.contains("--") {
            sanitized = sanitized.replacingOccurrences(of: "--", with: "-")
        }
        sanitized = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: "-"))

        if sanitized.isEmpty { sanitized = "pockast" }
        if sanitized.count > 50 {
            sanitized = String(sanitized.prefix(50))
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        }
        return sanitized
    }

    /// Builds `{sanitized-title}_{yyyy-MM-dd_HHmmss}.m4a` under the Pockast directory.
    /// If a collision exists, appends `_2`, `_3`, ... before the extension.
    static func destinationURL(for title: String, now: Date = Date()) throws -> URL {
        try ensureDirectory()

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let timestamp = formatter.string(from: now)

        let sanitized = sanitize(title: title)
        let baseName = "\(sanitized)_\(timestamp)"

        var candidate = pockastDirectory.appendingPathComponent("\(baseName).m4a")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = pockastDirectory.appendingPathComponent("\(baseName)_\(counter).m4a")
            counter += 1
        }
        return candidate
    }

    // MARK: - Listing

    /// Lists all `.m4a` files in the Pockast directory, newest first.
    static func listFiles() throws -> [AudioFile] {
        try ensureDirectory()
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey, .isRegularFileKey]
        let items = try fm.contentsOfDirectory(
            at: pockastDirectory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )

        let audioFiles = items.compactMap { url -> AudioFile? in
            guard url.pathExtension.lowercased() == "m4a" else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let created = values?.creationDate ?? Date.distantPast
            let size = values?.fileSize ?? 0
            let rawTitle = url.deletingPathExtension().lastPathComponent
            // Strip the trailing "_yyyy-MM-dd_HHmmss" timestamp for display.
            let title = Self.stripTrailingTimestamp(rawTitle)
            return AudioFile(
                id: UUID(),
                title: title,
                url: url,
                createdAt: created,
                fileSizeBytes: size
            )
        }
        return audioFiles.sorted { $0.createdAt > $1.createdAt }
    }

    private static func stripTrailingTimestamp(_ name: String) -> String {
        // Matches "_YYYY-MM-DD_HHMMSS" (optionally "_2", "_3"... collision suffix).
        let pattern = #"_\d{4}-\d{2}-\d{2}_\d{6}(_\d+)?$"#
        if let range = name.range(of: pattern, options: .regularExpression) {
            return String(name[..<range.lowerBound]).replacingOccurrences(of: "-", with: " ")
        }
        return name.replacingOccurrences(of: "-", with: " ")
    }

    // MARK: - Delete

    static func delete(url: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            throw LocalStorageError.fileNotFound(url)
        }
        try fm.removeItem(at: url)
    }

    // MARK: - JSON persistence helpers

    static func readJobsJSON() -> Data? {
        let url = jobsJSONURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try? Data(contentsOf: url)
    }

    static func writeJobsJSON(_ data: Data) throws {
        try ensureDirectory()
        try data.write(to: jobsJSONURL, options: [.atomic])
    }
}
