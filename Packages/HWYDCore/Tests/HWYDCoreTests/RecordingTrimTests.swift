import AVFoundation
import XCTest
@testable import HWYDCore

@MainActor final class RecordingTrimTests: XCTestCase {
    func testOverlapCannotSplitCorrectedPassageOnOtherTrack() throws {
        let voice = UUID()
        var kept = TranscriptSegment(start: 30, end: 42, speakerID: voice, source: .mic, text: "Corrected")
        kept.words = [TranscriptWord(text: "Corrected", start: 32, end: 33)]
        let earlier = TranscriptSegment(start: 5, end: 20, speakerID: nil, source: .system, text: "Earlier")
        let overlap = TranscriptSegment(start: 15, end: 25, speakerID: nil, source: .mic, text: "Overlap")
        let recording = Recording(title: "", duration: 100, segments: [earlier, overlap, kept])
        XCTAssertNil(RecordingTrim(start: 20, end: 100, in: recording))
        let selection = try XCTUnwrap(RecordingTrim(start: 25, end: 42, in: recording))
        let passages = selection.passages(in: recording)
        XCTAssertEqual(passages.map(\.id), [kept.id])
        XCTAssertEqual(passages.first?.speakerID, voice)
        XCTAssertEqual(passages.first?.text, "Corrected")
        XCTAssertEqual(passages.first?.start, 5)
        XCTAssertEqual(passages.first?.words, [TranscriptWord(text: "Corrected", start: 7, end: 8)])
    }

    private func fixture() throws -> (TemporaryAudioLocator, SessionStore, Recording) {
        let locator = try TemporaryAudioLocator()
        let store = try SessionStore(directory: locator.directory)
        let spans = [(0.0, 10.0), (10.0, 80.0), (80.0, 100.0)]
        let passages = spans.map { TranscriptSegment(start: $0.0, end: $0.1, speakerID: nil, source: .mic, text: "At " + String($0.0)) }
        var item = Recording(title: "Synthetic", duration: 100, segments: passages)
        let dir = try locator.sessionFolder(for: item.id)
        let chunk = AudioChunk(source: .mic, relativePath: dir.chunkPath("mic-000000.caf"), start: 0, duration: 100)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let file = try AVAudioFile(forWriting: locator.url(for: chunk), settings: format.settings)
        let second = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        second.frameLength = 16_000
        for index in 0..<100 {
            second.floatChannelData![0].update(repeating: Float(index) / 100, count: 16_000)
            try file.write(from: second)
        }
        item.audioChunks = [chunk]
        return (locator, store, item)
    }

    func testRepeatedTrimKeepsFirstDeadlineAndPurgesOriginalSamples() async throws {
        let (locator, store, fixture) = try fixture()
        let original = try await store.save(fixture)
        let now = Date(timeIntervalSince1970: 100)
        let first = try await store.trim(original, selection: XCTUnwrap(.init(start: 10, end: 100, in: original)), now: now)
        let second = try await store.trim(first, selection: XCTUnwrap(.init(start: 0, end: 70, in: first)), now: now.addingTimeInterval(60))
        XCTAssertEqual(second.trimExpiresAt, first.trimExpiresAt)
        let url = try locator.url(for: original.audioChunks[0])
        let partial = url.deletingPathExtension().appendingPathExtension("partial.caf")
        try FileManager.default.copyItem(at: url, to: partial)
        let descriptor = url.deletingLastPathComponent().appendingPathComponent("000000.json")
        try Data(#"{"start_frames":"0"}"#.utf8).write(to: descriptor)
        let deadline = try XCTUnwrap(first.trimExpiresAt)
        try await store.purgeExpiredTrims(now: deadline.addingTimeInterval(-1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try await store.purgeExpiredTrims(now: deadline)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: descriptor.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try locator.url(for: first.audioChunks[0]).path))
        let keptURL = try locator.url(for: second.audioChunks[0])
        XCTAssertEqual(try AudioEncoding.formatID(of: keptURL), kAudioFormatFLAC)
        let kept = try AVAudioFile(forReading: keptURL)
        XCTAssertEqual(kept.length, 70 * 16_000)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: kept.processingFormat, frameCapacity: 1))
        try kept.read(into: buffer)
        XCTAssertEqual(buffer.floatChannelData![0][0], 0.1, accuracy: 0.0001)
        let history = try await store.versions(for: original.id)
        XCTAssertTrue(history.allSatisfy { $0.segments.map(\.id) == [original.segments[1].id] })
    }

    func testUndoSecondCutRestoresEditsToPassageRemovedBySecondCut() async throws {
        let (locator, store, fixture) = try fixture()
        defer { withExtendedLifetime(locator) {} }
        let saved = try await store.save(fixture)
        let now = Date(timeIntervalSince1970: 200)
        var first = try await store.trim(saved, selection: XCTUnwrap(.init(start: 10, end: 100, in: saved)), now: now)
        first.segments[1].text = "Retained correction"
        first = try await store.save(first)
        let second = try await store.trim(first, selection: XCTUnwrap(.init(start: 0, end: 70, in: first)), now: now)
        let restored = try await store.restoreTrim(second, now: now)
        XCTAssertEqual(restored.segments.map(\.id), saved.segments.map(\.id))
        XCTAssertEqual(restored.segments.last?.text, "Retained correction")
    }

    func testSuggestionRequiresSpeechOnEachRemovedEdgeAndPreservesConsent() throws {
        var item = Recording(title: "Synthetic", duration: 1800, segments: [
            TranscriptSegment(start: 0, end: 600, speakerID: nil, source: .mic, text: "Early"),
            TranscriptSegment(start: 600, end: 1200, speakerID: nil, source: .system, text: "Meeting"),
            TranscriptSegment(start: 1200, end: 1800, speakerID: nil, source: .mic, text: "Late")
        ])
        item.audioChunks = [AudioChunk(source: .mic, relativePath: "test.caf", start: 0, duration: 1800)]
        let payload = Data(#"{"overview":"Meeting","decisions":[],"action_items":[],"details":[],"meeting_passages":["S2","S2"]}"#.utf8)
        let accepted = try AgentSummaryTask.accept(payload, recording: item)
        XCTAssertEqual(accepted.suggestedTrim, RecordingTrim(start: 600, end: 1200, in: item))
        let middle = item.segments[1].id.uuidString
        XCTAssertNil(RecordingTrim.suggestion(in: item, first: middle, last: middle, consent: [item.segments[0].id]))
        item.segments[2].end = 1500
        XCTAssertNil(try AgentSummaryTask.accept(payload, recording: item).suggestedTrim)
    }

    func testRestoreMergesKeptCorrectionsAndIdentifiesUntranscribedAudio() async throws {
        let (locator, store, fixture) = try fixture()
        defer { withExtendedLifetime(locator) {} }
        var pending = fixture
        pending.segments = []
        pending.transcriptState = .pending
        let saved = try await store.save(pending)
        let now = Date(timeIntervalSince1970: 200)
        var kept = try await store.trim(saved, selection: XCTUnwrap(.init(start: 10, end: 80, in: saved)), now: now)
        kept.segments = [TranscriptSegment(start: 0, end: 70, speakerID: nil, source: .mic, text: "Edited")]
        kept.transcriptState = .ready
        kept = try await store.save(kept)
        let restored = try await store.restoreTrim(kept, now: now)
        XCTAssertEqual(restored.audioChunks, fixture.audioChunks)
        XCTAssertEqual(restored.segments.first?.text, "Edited")
        XCTAssertEqual(restored.segments.first?.id, kept.segments.first?.id)
        XCTAssertEqual(restored.segments.first?.start, 10)
        XCTAssertEqual(restored.missingTranscriptRanges, [0..<10, 80..<100])
        XCTAssertEqual(restored.transcriptState, .pending)
        var failed = restored
        failed.transcriptState = .failed
        failed = try await store.save(failed)
        let recut = try await store.trim(failed, selection: XCTUnwrap(.init(start: 10, end: 100, in: failed)), now: now)
        XCTAssertEqual(recut.missingTranscriptRanges, [70..<90])
        XCTAssertEqual(recut.segments.first?.start, 0)
    }

    func testTimelineMergeRejectsOldOffsetsAndKeepsTitleEdit() async throws {
        let (locator, store, fixture) = try fixture()
        defer { withExtendedLifetime(locator) {} }
        let base = try await store.save(fixture)
        var local = base
        local.title = "New title"
        local.segments[0].text = "Changed while trimming"
        local.noteEntries = [.init(offset: 95, text: "Old timeline")]
        let remote = try await store.trim(base, selection: XCTUnwrap(.init(start: 10, end: 80, in: base)), now: .now)
        let merge = Recording.merge(base: base, local: local, remote: remote)
        XCTAssertEqual(merge.merged.title, local.title)
        XCTAssertEqual(merge.merged.noteEntries, remote.noteEntries)
        XCTAssertEqual(merge.merged.segments, remote.segments)
        XCTAssertEqual(merge.conflicts, [.noteEntries, .transcript])
    }

    func testRetentionExpiresUndoAndErasurePreventsRestore() async throws {
        let (locator, store, fixture) = try fixture()
        defer { withExtendedLifetime(locator) {} }
        var original = fixture
        let now = Date()
        original.endedAt = now.addingTimeInterval(-23 * 3600)
        let base = try await store.save(original)
        let kept = try await store.trim(base, selection: XCTUnwrap(.init(start: 10, end: 100, in: base)), retention: .oneDay, now: now)
        XCTAssertEqual(try XCTUnwrap(kept.trimExpiresAt).timeIntervalSince(now), 3600, accuracy: 0.001)
        let erasure = try await store.eraseAudio(base.id, now: now)
        let erased = try XCTUnwrap(erasure?.recording)
        XCTAssertFalse(erased.hasAudio)
        XCTAssertNil(erased.trimExpiresAt)
        let deadline = try await store.nextTrimDeadline()
        XCTAssertNil(deadline)
        do {
            _ = try await store.restoreTrim(kept, now: now)
            XCTFail("An erased session was restored")
        } catch StoreError.conflict {}
    }

    func testRecoveredVoicesKeepDistinctLabelsAndRetainedPassageIDs() throws {
        let known = Speaker(label: SummaryLanguage.current.voiceLabel(1))
        let partVoice = Speaker(label: known.label)
        let kept = TranscriptSegment(start: 10, end: 80, speakerID: known.id, source: .mic, text: "Corrected")
        var item = Recording(title: "", duration: 100, speakers: [known], segments: [kept])
        item.audioChunks = [.init(source: .mic, relativePath: "full.caf", start: 0, duration: 100)]
        item.missingTranscriptRanges = [80..<100]
        var part = item
        part.audioChunks = [.init(source: .mic, relativePath: "missing.caf", start: 0, duration: 20)]
        let request = TranscriptionRequest(recordingID: item.id, chunks: part.audioChunks)
        var result = TranscriptionResult(request: request, segments: [.init(start: 0, end: 5, speakerID: partVoice.id, source: .mic, text: "Tail")])
        result.speakers = [partVoice]
        try item.applyRecoveredTranscription(result, in: 80..<100, part: part, originalChunks: item.audioChunks)
        XCTAssertEqual(item.segments.first, kept)
        XCTAssertEqual(item.segments.last?.start, 80)
        XCTAssertEqual(item.speakers.map(\.label), [known.label, SummaryLanguage.current.voiceLabel(2)])
        XCTAssertEqual(item.transcriptState, .ready)
        XCTAssertNil(item.missingTranscriptRanges)
    }

    func testSweepRemovesUncommittedBoundaryAudioButKeepsUndoFiles() async throws {
        let (locator, store, fixture) = try fixture()
        let original = try await store.save(fixture)
        let first = try await store.trim(original, selection: XCTUnwrap(.init(start: 10, end: 100, in: original)), now: .now)
        let second = try await store.trim(first, selection: XCTUnwrap(.init(start: 0, end: 70, in: first)), now: .now)
        let firstPath = try locator.url(for: first.audioChunks[0])
        let stray = firstPath.deletingLastPathComponent().appendingPathComponent("trim-" + UUID().uuidString + ".caf")
        try FileManager.default.copyItem(at: firstPath, to: stray)
        _ = try await store.removeOrphanFiles(now: Date().addingTimeInterval(SessionFiles.orphanQuietPeriod + 60))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stray.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstPath.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try locator.url(for: second.audioChunks[0]).path))
    }

    func testInterruptedResumeKeepsOnlyRetainedAndNewAudio() async throws {
        let (locator, store, fixture) = try fixture()
        let base = try await store.save(fixture)
        let kept = try await store.trim(base, selection: XCTUnwrap(.init(start: 10, end: 80, in: base)), now: .now)
        let folder = try locator.sessionFolder(for: base.id)
        let source = try locator.url(for: base.audioChunks[0])
        for track in [AudioSource.mic, .system] {
            try FileManager.default.copyItem(at: source, to: folder.url.appendingPathComponent(track.rawValue + "-000001.caf"))
        }
        try Data(#"{"start_frames":"1120000"}"#.utf8).write(to: folder.url.appendingPathComponent("000001.json"))
        try Data(#"{"start_frames":"0"}"#.utf8).write(to: folder.url.appendingPathComponent("000000.json"))
        var resumed = kept
        resumed.state = .recording
        _ = try await store.save(resumed)
        let count = try await store.recoverInterrupted()
        XCTAssertEqual(count, 1)
        let recovered = try await store.recording(base.id)
        XCTAssertEqual(recovered.state, .interrupted)
        XCTAssertEqual(recovered.audioChunks.map(\.start), [0, 70, 70])
        XCTAssertFalse(recovered.audioChunks.contains(base.audioChunks[0]))
    }
}
