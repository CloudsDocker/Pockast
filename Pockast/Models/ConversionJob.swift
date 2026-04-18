//
//  ConversionJob.swift
//  Pockast
//

import Foundation

struct ConversionJob: Codable, Identifiable, Equatable {
    let id: UUID
    let sourceURL: String?          // nil if plain text input
    var title: String
    let addedAt: Date
    var status: JobStatus
    var outputFilename: String?     // relative filename only — NOT full path
    var errorMessage: String?
    var progress: Double            // 0.0 – 1.0
    var wordCount: Int
    var estimatedMinutes: Int       // wordCount / 150

    init(
        id: UUID = UUID(),
        sourceURL: String? = nil,
        title: String,
        addedAt: Date = Date(),
        status: JobStatus = .pending,
        outputFilename: String? = nil,
        errorMessage: String? = nil,
        progress: Double = 0.0,
        wordCount: Int = 0,
        estimatedMinutes: Int = 0
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.title = title
        self.addedAt = addedAt
        self.status = status
        self.outputFilename = outputFilename
        self.errorMessage = errorMessage
        self.progress = progress
        self.wordCount = wordCount
        self.estimatedMinutes = estimatedMinutes
    }

    /// Reconstruct full output URL at runtime — the sandbox path changes between app updates,
    /// so we persist only the filename.
    var outputURL: URL? {
        guard let outputFilename else { return nil }
        return LocalStorage.pockastDirectory.appendingPathComponent(outputFilename)
    }

    var subtitle: String {
        let wordsText = wordCount > 0
            ? "\(wordCount.formatted()) words"
            : "—"
        let durationText = estimatedMinutes > 0
            ? "~\(estimatedMinutes) min"
            : ""
        return [wordsText, durationText].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
