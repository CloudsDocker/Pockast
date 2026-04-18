//
//  TTSEngine.swift
//  Pockast
//
//  Converts plain text to a compressed .m4a file using AVSpeechSynthesizer
//  plus AVAssetWriter for direct AAC encoding. We skip the PCM-on-disk step
//  by feeding each PCM buffer produced by the synthesizer straight into an
//  AVAssetWriterInput.
//

import Foundation
import AVFoundation
import NaturalLanguage

enum TTSError: Error, LocalizedError {
    case emptyText
    case exportFailed
    case noAudioFormat
    case sampleBufferConversionFailed

    var errorDescription: String? {
        switch self {
        case .emptyText:                    return "There is no text to convert."
        case .exportFailed:                 return "Audio export failed."
        case .noAudioFormat:                return "TTS produced no audio data."
        case .sampleBufferConversionFailed: return "Could not convert audio buffer for encoding."
        }
    }
}

actor TTSEngine {

    // Re-create per conversion so state doesn't leak between jobs.
    private var synthesizer = AVSpeechSynthesizer()
    private var isCancelled = false

    func cancel() {
        isCancelled = true
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// Convert text to .m4a at outputURL. Calls progressHandler(0.0...1.0) on MainActor.
    func convert(
        text: String,
        voice: AVSpeechSynthesisVoice?,
        rate: Float,
        outputURL: URL,
        progressHandler: @escaping @MainActor (Double) -> Void
    ) async throws {

        isCancelled = false
        synthesizer = AVSpeechSynthesizer()

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TTSError.emptyText
        }

        // Pick a voice. If none provided, fall back to a voice matching the text's language.
        let chosenVoice = voice ?? Self.bestVoice(for: trimmed)

        // Remove any stale file at the destination — AVAssetWriter refuses to overwrite.
        let fm = FileManager.default
        if fm.fileExists(atPath: outputURL.path) {
            try? fm.removeItem(at: outputURL)
        }

        // Step 1 — chunk at sentence boundaries (~3000 chars).
        let chunks = Self.splitIntoChunks(trimmed)
        guard !chunks.isEmpty else { throw TTSError.emptyText }

        // Step 2 — set up AVAssetWriter for direct AAC output.
        let assetWriter = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 22_050,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64_000
        ]
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        writerInput.expectsMediaDataInRealTime = false
        assetWriter.add(writerInput)

        guard assetWriter.startWriting() else {
            throw assetWriter.error ?? TTSError.exportFailed
        }
        assetWriter.startSession(atSourceTime: .zero)

        // Step 3 — process each chunk with synthesizer.write.
        var audioFormat: AVAudioFormat? = nil
        var sampleOffset: AVAudioFramePosition = 0
        var receivedAnyAudio = false

        for (index, chunk) in chunks.enumerated() {
            if isCancelled {
                assetWriter.cancelWriting()
                try? fm.removeItem(at: outputURL)
                throw CancellationError()
            }

            let utterance = AVSpeechUtterance(string: chunk)
            utterance.voice = chosenVoice
            utterance.rate = rate

            // Each call to synthesizer.write delivers buffers repeatedly on an internal
            // queue and then delivers one final empty/short buffer to signal completion.
            // We resume the continuation on that final buffer.
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in

                // Capture a mutable flag to guarantee single-resume.
                var didResume = false
                let resumeOnce: (Result<Void, Error>) -> Void = { result in
                    if didResume { return }
                    didResume = true
                    continuation.resume(with: result)
                }

                synthesizer.write(utterance) { buffer in
                    guard let pcmBuffer = buffer as? AVAudioPCMBuffer else {
                        // Non-PCM buffer — treat as end of utterance.
                        resumeOnce(.success(()))
                        return
                    }

                    if pcmBuffer.frameLength == 0 {
                        // Final marker buffer.
                        resumeOnce(.success(()))
                        return
                    }

                    receivedAnyAudio = true

                    // Capture format from the FIRST non-empty buffer — do not hardcode.
                    if audioFormat == nil {
                        audioFormat = pcmBuffer.format
                    }

                    guard let sampleBuffer = pcmBuffer.toCMSampleBuffer(atOffset: sampleOffset) else {
                        resumeOnce(.failure(TTSError.sampleBufferConversionFailed))
                        return
                    }

                    // AVAssetWriterInput is not async-safe — block briefly until it's ready.
                    while !writerInput.isReadyForMoreMediaData {
                        Thread.sleep(forTimeInterval: 0.005)
                    }
                    writerInput.append(sampleBuffer)
                    sampleOffset += AVAudioFramePosition(pcmBuffer.frameLength)
                }
            }

            let progress = Double(index + 1) / Double(chunks.count)
            await progressHandler(progress)
        }

        // Step 4 — finalize.
        writerInput.markAsFinished()
        await assetWriter.finishWriting()

        if assetWriter.status == .failed {
            try? fm.removeItem(at: outputURL)
            throw assetWriter.error ?? TTSError.exportFailed
        }

        if !receivedAnyAudio {
            try? fm.removeItem(at: outputURL)
            throw TTSError.noAudioFormat
        }
    }

    // MARK: - Chunking

    static func splitIntoChunks(_ text: String, maxChars: Int = 3_000) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var chunks: [String] = []
        var current = ""

        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = String(text[range])
            if current.count + sentence.count > maxChars && !current.isEmpty {
                chunks.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current = sentence
            } else {
                current += sentence
            }
            return true
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { chunks.append(tail) }

        // Safety net: if NLTokenizer found nothing (e.g. a single long line with no
        // sentence boundaries), hard-split on maxChars so we still produce audio.
        if chunks.isEmpty && !text.isEmpty {
            var remaining = text
            while !remaining.isEmpty {
                let take = remaining.prefix(maxChars)
                chunks.append(String(take))
                remaining = String(remaining.dropFirst(take.count))
            }
        }
        return chunks
    }

    // MARK: - Voice selection

    /// Picks the best on-device voice for the text's detected language.
    /// Prefers Enhanced/Premium quality where available.
    static func bestVoice(for text: String) -> AVSpeechSynthesisVoice? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let detected = recognizer.dominantLanguage?.rawValue ?? "en-US"

        let all = AVSpeechSynthesisVoice.speechVoices()

        // Exact language-region match first (e.g. "en-US"), then language prefix match (e.g. "en").
        let langPrefix = detected.split(separator: "-").first.map(String.init) ?? detected
        let candidates = all.filter {
            $0.language == detected || $0.language.hasPrefix(langPrefix + "-") || $0.language == langPrefix
        }

        let byQuality = candidates.sorted { lhs, rhs in
            qualityRank(lhs.quality) > qualityRank(rhs.quality)
        }

        return byQuality.first
            ?? AVSpeechSynthesisVoice(language: detected)
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    private static func qualityRank(_ q: AVSpeechSynthesisVoiceQuality) -> Int {
        switch q {
        case .premium:  return 3
        case .enhanced: return 2
        case .default:  return 1
        @unknown default: return 0
        }
    }
}

// MARK: - AVAudioPCMBuffer → CMSampleBuffer
// Necessary boilerplate — AVAssetWriterInput consumes CMSampleBuffer, but
// AVSpeechSynthesizer delivers AVAudioPCMBuffer. We build the CMBlockBuffer
// from the PCM byte backing, then wrap it with the format description.

private extension AVAudioPCMBuffer {

    /// Produce a CMSampleBuffer suitable for AVAssetWriterInput.append(_:),
    /// stamped at `offset` frames within the session's timeline.
    func toCMSampleBuffer(atOffset offset: AVAudioFramePosition) -> CMSampleBuffer? {
        let asbd = self.format.streamDescription
        let sampleRate = Int32(asbd.pointee.mSampleRate)
        let frameCount = CMItemCount(self.frameLength)
        let bytesPerFrame = Int(asbd.pointee.mBytesPerFrame)

        guard frameCount > 0, bytesPerFrame > 0 else { return nil }
        // Use the mutable accessor — avoids the unsafe `UnsafeMutablePointer(mutating:)` cast.
        guard let abl = UnsafeMutableAudioBufferListPointer(self.mutableAudioBufferList).first else {
            return nil
        }
        guard let sourcePtr = abl.mData else { return nil }

        let totalBytes = frameCount * bytesPerFrame

        // Create a writable CMBlockBuffer and copy the PCM bytes into it.
        // Copying here is deliberate — the synthesizer may reuse its buffer after the callback returns.
        var blockBuffer: CMBlockBuffer?
        let allocStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: totalBytes,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: totalBytes,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard allocStatus == kCMBlockBufferNoErr, let block = blockBuffer else { return nil }

        // Ensure the block has memory allocated.
        let assureStatus = CMBlockBufferAssureBlockMemory(block)
        guard assureStatus == kCMBlockBufferNoErr else { return nil }

        let copyStatus = CMBlockBufferReplaceDataBytes(
            with: sourcePtr,
            blockBuffer: block,
            offsetIntoDestination: 0,
            dataLength: totalBytes
        )
        guard copyStatus == kCMBlockBufferNoErr else { return nil }

        // Build the CMFormatDescription from the AVAudioFormat.
        var formatDescription: CMAudioFormatDescription?
        let fdStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        guard fdStatus == noErr, let formatDesc = formatDescription else { return nil }

        let timingInfo = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: sampleRate),
            presentationTimeStamp: CMTime(value: CMTimeValue(offset), timescale: sampleRate),
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDesc,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: [timingInfo],
            sampleSizeEntryCount: 1,
            sampleSizeArray: [bytesPerFrame],
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr else { return nil }
        return sampleBuffer
    }
}
