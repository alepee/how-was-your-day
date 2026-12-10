import AVFoundation
import Foundation

extension RecordingTrim {
    /// Fully retained chunks keep their files. A boundary inside a chunk gets a
    /// new CAF so every downstream reader sees exactly the retained samples.
    func prepareAudio(for recording: Recording, audio: any AudioLocator) throws -> [AudioChunk] {
        let folder = try audio.sessionFolder(for: recording.id)
        var created: [URL] = []
        do {
            return try recording.audioChunks.compactMap { chunk in
                let from = max(start, chunk.start)
                let until = min(end, chunk.start + chunk.duration)
                guard from < until else { return nil }
                var kept = chunk
                kept.start = from - start
                if from == chunk.start && until == chunk.start + chunk.duration { return kept }
                let input = try AVAudioFile(forReading: audio.url(for: chunk))
                let rate = input.processingFormat.sampleRate
                let first = AVAudioFramePosition(((from - chunk.start) * rate).rounded())
                let last = min(input.length, AVAudioFramePosition(((until - chunk.start) * rate).rounded()))
                guard last > first else { return nil }
                kept.id = UUID()
                kept.relativePath = folder.chunkPath("trim-\(kept.id.uuidString).caf")
                kept.duration = Double(last - first) / rate
                let path = try audio.url(for: kept)
                created.append(path)
                let output = try AVAudioFile(forWriting: path, settings: input.fileFormat.settings,
                                             commonFormat: input.processingFormat.commonFormat,
                                             interleaved: input.processingFormat.isInterleaved)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 8192) else {
                    throw CocoaError(.fileReadUnknown)
                }
                input.framePosition = first
                while input.framePosition < last {
                    try Task.checkCancellation()
                    let count = AVAudioFrameCount(min(Int64(buffer.frameCapacity), last - input.framePosition))
                    try input.read(into: buffer, frameCount: count)
                    guard buffer.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
                    try output.write(from: buffer)
                }
                return kept
            }
        } catch {
            for path in created { try? FileManager.default.removeItem(at: path) }
            throw error
        }
    }
}

extension RecordingTrim {
    @concurrent public static func prepareMissingAudio(_ range: Range<Double>, recording: Recording, audio: any AudioLocator) async throws -> [AudioChunk] {
        try Self(missing: range).prepareAudio(for: recording, audio: audio)
    }

    public static func removeTemporaryAudio(_ chunks: [AudioChunk], original: Recording, audio: any AudioLocator) {
        let originals = Set(original.audioChunks.map(\.id))
        for chunk in chunks where !originals.contains(chunk.id) { try? FileManager.default.removeItem(at: audio.url(for: chunk)) }
    }
}

extension Recording {
    public mutating func addMissingPassages(_ result: TranscriptionResult, in range: Range<Double>) {
        if transcription == nil {
            transcription = TranscriptionProvenance(engine: result.engine, diarizationEngine: result.diarizationEngine,
                echoCancellationEngine: result.echoCancellationEngine, voiceProcessingEngine: result.voiceProcessingEngine,
                locale: result.request.locale, createdAt: result.createdAt, languageDetection: result.languageDetection)
        }
        for var segment in result.segments {
            segment.start += range.lowerBound
            segment.end += range.lowerBound
            segment.words = segment.words?.map { TranscriptWord(text: $0.text, start: $0.start + range.lowerBound, end: $0.end + range.lowerBound) }
            segments.append(segment)
        }
        segments.sort { $0.start < $1.start }
        let known = Set(speakers.map(\.id))
        speakers += (result.speakers ?? []).filter { !known.contains($0.id) }
        missingTranscriptRanges?.removeFirst()
        if missingTranscriptRanges?.isEmpty == true { missingTranscriptRanges = nil; transcriptState = .ready }
        transcriptVersion += 1
    }
}
