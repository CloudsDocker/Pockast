//
//  HomeView.swift
//  Pockast
//

import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState
    let queue: JobQueue

    @State private var showingAdd = false
    @State private var showingSettings = false
    @State private var shareItem: ShareItem?

    var body: some View {
        NavigationStack {
            Group {
                if appState.jobs.isEmpty {
                    emptyState
                } else {
                    jobList
                }
            }
            .navigationTitle("Pockast")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAdd = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add")
                }
            }
            .sheet(isPresented: $showingAdd) {
                AddJobView(queue: queue)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
                    .environment(appState)
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(items: [item.url])
            }
        }
    }

    // MARK: - Empty

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("Tap + to convert a webpage or article")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - List

    private var jobList: some View {
        List {
            Section {
                ForEach(appState.jobs) { job in
                    JobRowView(job: job)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if job.status == .done, let url = job.outputURL,
                               FileManager.default.fileExists(atPath: url.path) {
                                shareItem = ShareItem(url: url)
                            }
                        }
                }
                .onDelete { indexSet in
                    for idx in indexSet {
                        let job = appState.jobs[idx]
                        queue.delete(jobID: job.id)
                    }
                }
            } footer: {
                Text("Keep Pockast open during conversion for long articles.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }
}

private struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}
