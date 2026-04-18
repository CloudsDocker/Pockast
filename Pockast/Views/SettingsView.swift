//
//  SettingsView.swift
//  Pockast
//

import SwiftUI
import AVFoundation
import UIKit

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    private var voices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
    }

    private var groupedVoices: [(language: String, voices: [AVSpeechSynthesisVoice])] {
        let groups = Dictionary(grouping: voices, by: { $0.language })
        return groups
            .map { (language: $0.key, voices: $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.language < $1.language }
    }

    var body: some View {
        @Bindable var appState = appState

        NavigationStack {
            Form {

                // MARK: Voice

                Section("Voice") {
                    NavigationLink {
                        VoicePickerView()
                            .environment(appState)
                    } label: {
                        HStack {
                            Text("Voice")
                            Spacer()
                            Text(currentVoiceDisplayName())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                // MARK: Rate

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Speed")
                            Spacer()
                            Text(String(format: "%.1f×", appState.speechRateNormalized))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $appState.speechRateNormalized, in: 0.3...2.0, step: 0.1)
                    }
                } footer: {
                    Text("Applies to future conversions. 1.0× is the system default.")
                }

                // MARK: Files

                Section("Files") {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Location")
                            Text("On My iPhone → Pockast")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Open") {
                            if let url = URL(string: "shareddocuments://") {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                }

                // MARK: About

                Section("About") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(versionString)
                            .foregroundStyle(.secondary)
                    }
                    Link(destination: URL(string: "https://github.com")!) {
                        Text("Made with Pockast")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func currentVoiceDisplayName() -> String {
        if let id = appState.selectedVoiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: id) {
            return "\(voice.name) (\(voice.language))"
        }
        return "Automatic"
    }

    private var versionString: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "\(short) (\(build))"
    }
}

// MARK: - Voice picker

private struct VoicePickerView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    private var groupedVoices: [(language: String, voices: [AVSpeechSynthesisVoice])] {
        let groups = Dictionary(grouping: AVSpeechSynthesisVoice.speechVoices(), by: { $0.language })
        return groups
            .map { (language: $0.key, voices: $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.language < $1.language }
    }

    var body: some View {
        List {
            Section {
                Button {
                    appState.selectedVoiceIdentifier = nil
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Automatic")
                                .foregroundStyle(Color.primary)
                            Text("Pockast picks based on the text's language")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if appState.selectedVoiceIdentifier == nil {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }

            ForEach(groupedVoices, id: \.language) { group in
                Section(localeName(for: group.language)) {
                    ForEach(group.voices, id: \.identifier) { voice in
                        Button {
                            appState.selectedVoiceIdentifier = voice.identifier
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(voice.name)
                                        .foregroundStyle(Color.primary)
                                    Text(qualityLabel(voice.quality))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if voice.identifier == appState.selectedVoiceIdentifier {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Voice")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func localeName(for code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    private func qualityLabel(_ q: AVSpeechSynthesisVoiceQuality) -> String {
        switch q {
        case .premium:  return "Premium"
        case .enhanced: return "Enhanced"
        case .default:  return "Default"
        @unknown default: return "Unknown"
        }
    }
}
