//
//  AppState.swift
//  Pockast
//
//  Global @Observable state. Holds the job list and user settings. The JobQueue
//  mutates jobs via callbacks marshaled to the main actor.
//

import Foundation
import SwiftUI
import AVFoundation

@MainActor
@Observable
final class AppState {

    // MARK: - Jobs
    var jobs: [ConversionJob] = []

    // MARK: - Settings (persisted via UserDefaults — only primitives, not job data)
    var selectedVoiceIdentifier: String? {
        didSet {
            UserDefaults.standard.set(selectedVoiceIdentifier, forKey: Keys.voiceIdentifier)
        }
    }

    /// Speech rate, 0.3 – 2.0 mapped later to AVSpeechUtterance's rate range.
    var speechRateNormalized: Double {
        didSet {
            UserDefaults.standard.set(speechRateNormalized, forKey: Keys.speechRate)
        }
    }

    private enum Keys {
        static let voiceIdentifier = "pockast.voice.identifier"
        static let speechRate      = "pockast.voice.rate"
    }

    init() {
        self.selectedVoiceIdentifier = UserDefaults.standard.string(forKey: Keys.voiceIdentifier)
        let stored = UserDefaults.standard.double(forKey: Keys.speechRate)
        self.speechRateNormalized = stored > 0 ? stored : 1.0
    }

    // MARK: - Voice helpers

    /// Resolves the user's preferred voice, or nil to let TTSEngine auto-pick.
    func currentVoice() -> AVSpeechSynthesisVoice? {
        guard let id = selectedVoiceIdentifier else { return nil }
        return AVSpeechSynthesisVoice(identifier: id)
    }

    /// Maps the normalized 0.3–2.0 speech rate to AVSpeechUtterance's native rate.
    func currentUtteranceRate() -> Float {
        let minRate = AVSpeechUtteranceMinimumSpeechRate   // ~0.0
        let defaultRate = AVSpeechUtteranceDefaultSpeechRate
        let maxRate = AVSpeechUtteranceMaximumSpeechRate   // ~1.0

        let n = Float(speechRateNormalized)
        if n <= 1.0 {
            // 0.3 → min, 1.0 → default
            let t = (n - 0.3) / (1.0 - 0.3)
            return minRate + t * (defaultRate - minRate)
        } else {
            // 1.0 → default, 2.0 → max
            let t = (n - 1.0) / (2.0 - 1.0)
            return defaultRate + t * (maxRate - defaultRate)
        }
    }

    // MARK: - Job CRUD used by the queue

    func upsert(_ job: ConversionJob) {
        if let idx = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[idx] = job
        } else {
            jobs.insert(job, at: 0)
        }
    }

    func updateProgress(id: UUID, progress: Double) {
        if let idx = jobs.firstIndex(where: { $0.id == id }) {
            jobs[idx].progress = progress
        }
    }

    func remove(id: UUID) {
        jobs.removeAll { $0.id == id }
    }
}
