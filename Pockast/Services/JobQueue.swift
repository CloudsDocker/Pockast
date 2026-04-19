//
//  JobQueue.swift
//  Pockast
//
//  Serial async queue. Accepts jobs via enqueue(_:), persists the list as JSON
//  to Documents/Pockast/jobs.json, and runs them one at a time by pulling from
//  an internal AsyncStream.
//

import Foundation
import UIKit

@MainActor
final class JobQueue {

    private let state: AppState
    private let extractor = TextExtractor()
    private var ttsEngine = TTSEngine()

    // The input side of an AsyncStream of job IDs to run. The consumer task
    // reads IDs and processes them serially.
    private var inputContinuation: AsyncStream<UUID>.Continuation?
    private var consumerTask: Task<Void, Never>?

    // Tracked for proper background task expiration behavior.
    private var currentBackgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    private let maxHistory = 20

    init(state: AppState) {
        self.state = state
    }

    // MARK: - Lifecycle

    /// Restore persisted jobs and start the serial consumer.
    func start() {
        loadFromDisk()
        resumeInterruptedJobs()
        startConsumerLoop()
        // Re-enqueue any jobs that are still pending or were reset from in-progress.
        for job in state.jobs where job.status == .pending {
            inputContinuation?.yield(job.id)
        }
        importPendingFromExtension()
    }

    /// Stop consuming. Does not cancel an in-flight conversion mid-chunk.
    func stop() {
        inputContinuation?.finish()
        consumerTask?.cancel()
        consumerTask = nil
    }

    // MARK: - Public API

    /// Enqueue a job for a URL string or raw text. Returns the created job.
    /// For plain text, the body is saved to a sidecar file so the job can be
    /// resumed after app relaunch.
    @discardableResult
    func enqueue(input: String) -> ConversionJob {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let isURL = trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://")

        let provisionalTitle: String
        if isURL, let url = URL(string: trimmed) {
            provisionalTitle = url.host ?? "Article"
        } else {
            let firstLine = trimmed
                .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
                .first.map(String.init) ?? ""
            provisionalTitle = String(firstLine.prefix(60))
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .ifEmpty("Pasted text")
        }

        let job = ConversionJob(
            sourceURL: isURL ? trimmed : nil,
            title: provisionalTitle,
            status: .pending,
            wordCount: isURL ? 0 : TextExtractor.countWords(trimmed)
        )

        state.upsert(job)
        if !isURL {
            saveSidecarText(trimmed, for: job.id)
        }
        persistToDisk()
        inputContinuation?.yield(job.id)
        return job
    }

    /// Remove a job and its output file from disk.
    func delete(jobID: UUID) {
        if let job = state.jobs.first(where: { $0.id == jobID }),
           let outputURL = job.outputURL {
            try? LocalStorage.delete(url: outputURL)
        }
        state.remove(id: jobID)
        persistToDisk()
    }

    /// Cancel whatever's in flight and mark it failed. Does not remove it.
    func cancelActive() async {
        await ttsEngine.cancel()
    }

    // MARK: - Persistence

    private func loadFromDisk() {
        guard let data = LocalStorage.readJobsJSON() else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([ConversionJob].self, from: data) {
            state.jobs = decoded
        }
    }

    private func persistToDisk() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(state.jobs) {
            try? LocalStorage.writeJobsJSON(data)
        }
    }

    private func resumeInterruptedJobs() {
        for idx in state.jobs.indices {
            let s = state.jobs[idx].status
            if s == .extracting || s == .converting {
                state.jobs[idx].status = .pending
                state.jobs[idx].progress = 0
                state.jobs[idx].errorMessage = nil
            }
        }
        trimHistory()
        persistToDisk()
    }

    private func trimHistory() {
        let done = state.jobs.enumerated().filter { $0.element.status == .done }
        let excess = done.count - maxHistory
        if excess > 0 {
            // Remove oldest .done jobs (by addedAt ascending) and their files.
            let sortedOldest = done.sorted { $0.element.addedAt < $1.element.addedAt }
            let victims = sortedOldest.prefix(excess)
            for v in victims {
                if let output = v.element.outputURL {
                    try? LocalStorage.delete(url: output)
                }
                state.remove(id: v.element.id)
            }
        }
    }

    // MARK: - Consumer loop

    private func startConsumerLoop() {
        let stream = AsyncStream<UUID> { cont in
            self.inputContinuation = cont
        }

        consumerTask = Task { [weak self] in
            for await jobID in stream {
                guard let self else { return }
                await self.process(jobID: jobID)
            }
        }
    }

    private func process(jobID: UUID) async {
        guard let idx = state.jobs.firstIndex(where: { $0.id == jobID }) else { return }
        var job = state.jobs[idx]

        beginBackgroundTask()
        defer { endBackgroundTask() }

        do {
            // 1. Extract / wrap text.
            job.status = .extracting
            job.errorMessage = nil
            state.upsert(job)
            persistToDisk()

            let content: ExtractedContent
            if let sourceURL = job.sourceURL, let url = URL(string: sourceURL) {
                content = try await extractor.extract(from: url)
            } else if job.sourceURL == nil {
                // Plain text input — reconstruct from the title we stored? No: we don't
                // keep the raw text separately. For plain-text jobs, we capture body
                // by using the title itself ONLY if it was short; otherwise, pasted text
                // is passed through at enqueue-time. See note below: we persist the raw
                // body via a sidecar file so restarts can resume.
                if let body = loadSidecarText(for: job.id) {
                    content = extractor.nonActorWrap(plainText: body)
                } else {
                    throw TextExtractorError.emptyBody
                }
            } else {
                throw TextExtractorError.invalidURL
            }

            job.title = content.title.isEmpty ? job.title : content.title
            job.wordCount = content.wordCount
            job.estimatedMinutes = max(1, Int((Double(content.wordCount) / 150.0).rounded()))
            job.status = .converting
            job.progress = 0
            state.upsert(job)
            persistToDisk()

            // 2. Convert to audio.
            let destination = try LocalStorage.destinationURL(for: job.title)
            let voice = state.currentVoice()
            let rate = state.currentUtteranceRate()
            let localID = job.id

            try await ttsEngine.convert(
                text: content.body,
                voice: voice,
                rate: rate,
                outputURL: destination,
                progressHandler: { [weak self] progress in
                    guard let self else { return }
                    self.state.updateProgress(id: localID, progress: progress)
                }
            )

            // 3. Mark done.
            job = state.jobs.first(where: { $0.id == localID }) ?? job
            job.status = .done
            job.progress = 1.0
            job.outputFilename = destination.lastPathComponent
            state.upsert(job)
            deleteSidecarText(for: job.id)
            trimHistory()
            persistToDisk()

        } catch is CancellationError {
            job = state.jobs.first(where: { $0.id == jobID }) ?? job
            job.status = .failed
            job.errorMessage = "Cancelled."
            state.upsert(job)
            persistToDisk()
        } catch {
            job = state.jobs.first(where: { $0.id == jobID }) ?? job
            job.status = .failed
            job.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            state.upsert(job)
            persistToDisk()
        }
    }

    // MARK: - Background task wrapping

    private func beginBackgroundTask() {
        let app = UIApplication.shared
        currentBackgroundTaskID = app.beginBackgroundTask(withName: "com.pockast.conversion") { [weak self] in
            // Expiration — iOS is about to suspend us. Tell TTS to stop and end the task.
            Task { await self?.ttsEngine.cancel() }
            self?.endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        if currentBackgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(currentBackgroundTaskID)
            currentBackgroundTaskID = .invalid
        }
    }

    // MARK: - Share Extension inbox

    /// Called on app launch and when app becomes active.
    /// Reads any pending imports written by the Share Extension via App Group and enqueues them.
    func importPendingFromExtension() {
        let appGroupID = "group.com.pockast.app"
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else { return }
        let pendingDir = container.appendingPathComponent("pending", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: pendingDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return }

        struct PendingImport: Decodable { let title: String; let body: String }

        for file in files where file.pathExtension == "json" {
            defer { try? FileManager.default.removeItem(at: file) }
            guard let data = try? Data(contentsOf: file),
                  let item = try? JSONDecoder().decode(PendingImport.self, from: data) else { continue }

            let body = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }

            let job = ConversionJob(
                sourceURL: nil,
                title: item.title.isEmpty ? "Imported document" : item.title,
                status: .pending,
                wordCount: TextExtractor.countWords(body)
            )
            state.upsert(job)
            saveSidecarText(body, for: job.id)
            persistToDisk()
            inputContinuation?.yield(job.id)
        }
    }

    // MARK: - Sidecar text persistence for plain-text jobs

    /// For plain-text (non-URL) jobs we save the raw pasted text to a sidecar file
    /// so the job queue can resume it after app relaunch. Deleted on success.
    func saveSidecarText(_ text: String, for jobID: UUID) {
        try? LocalStorage.ensureDirectory()
        let url = LocalStorage.pockastDirectory.appendingPathComponent("job-\(jobID.uuidString).txt")
        try? text.data(using: .utf8)?.write(to: url, options: [.atomic])
    }

    private func loadSidecarText(for jobID: UUID) -> String? {
        let url = LocalStorage.pockastDirectory.appendingPathComponent("job-\(jobID.uuidString).txt")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func deleteSidecarText(for jobID: UUID) {
        let url = LocalStorage.pockastDirectory.appendingPathComponent("job-\(jobID.uuidString).txt")
        try? FileManager.default.removeItem(at: url)
    }

}

// MARK: - Small conveniences

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

// Non-actor wrap helper so JobQueue doesn't need to hop into the extractor
// actor for a pure in-memory operation.
extension TextExtractor {
    nonisolated func nonActorWrap(plainText: String) -> ExtractedContent {
        let trimmed = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = TextExtractor.countWords(trimmed)
        let firstLine = trimmed
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first.map(String.init) ?? "Pasted text"
        let title = String(firstLine.prefix(80))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .ifEmpty("Pasted text")
        return ExtractedContent(title: title, body: trimmed, wordCount: words)
    }
}
