//
//  JobRowView.swift
//  Pockast
//

import SwiftUI

struct JobRowView: View {
    let job: ConversionJob

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(job.title)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                statusBadge
            }

            HStack(spacing: 6) {
                if let host = job.sourceURL.flatMap(URL.init(string:))?.host {
                    Image(systemName: "link")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(host)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if job.sourceURL == nil {
                    Image(systemName: "doc.text")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("Pasted text")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(job.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)

            if job.status == .converting || job.status == .extracting {
                ProgressView(value: job.progress)
                    .progressViewStyle(.linear)
                    .tint(job.status.tintColor)
            }

            if job.status == .failed, let msg = job.errorMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 4)
    }

    private var statusBadge: some View {
        Text(job.status.displayName)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(job.status.tintColor.opacity(0.15))
            .foregroundStyle(job.status.tintColor)
            .clipShape(Capsule())
    }
}

#Preview {
    List {
        JobRowView(job: ConversionJob(
            sourceURL: "https://example.com/a",
            title: "A long example article title that may wrap two lines on the screen",
            status: .converting,
            progress: 0.4,
            wordCount: 1240,
            estimatedMinutes: 8
        ))
        JobRowView(job: ConversionJob(
            title: "Pasted snippet",
            status: .done,
            outputFilename: "abc.m4a",
            wordCount: 320,
            estimatedMinutes: 2
        ))
        JobRowView(job: ConversionJob(
            sourceURL: "https://twitter.com/x/status/1",
            title: "twitter.com",
            status: .failed,
            errorMessage: "This page requires JavaScript to load.",
            wordCount: 0
        ))
    }
}
