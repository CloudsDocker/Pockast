//
//  AddJobView.swift
//  Pockast
//

import SwiftUI

struct AddJobView: View {
    @Environment(\.dismiss) private var dismiss
    let queue: JobQueue

    @State private var input: String = ""
    @FocusState private var editorFocused: Bool

    private var trimmed: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isURL: Bool {
        let lower = trimmed.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://")
    }

    private var canConvert: Bool {
        !trimmed.isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {

                Text(isURL ? "URL detected" : "Plain text")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isURL ? .blue : .secondary)
                    .padding(.horizontal, 4)

                TextEditor(text: $input)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color(.secondarySystemBackground))
                    )
                    .focused($editorFocused)
                    .frame(minHeight: 160)

                if !trimmed.isEmpty && !isURL {
                    Text("\(TextExtractor.countWords(trimmed).formatted()) words · ~\(max(1, TextExtractor.countWords(trimmed) / 150)) min")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }

                Spacer()
            }
            .padding()
            .navigationTitle("Add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Convert") {
                        queue.enqueue(input: trimmed)
                        dismiss()
                    }
                    .disabled(!canConvert)
                    .bold()
                }
            }
            .onAppear { editorFocused = true }
        }
    }
}
