import XCTest
@testable import HWYDCore

final class AudioRetentionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func session(endedDaysAgo days: Double, title: String = "Session") -> Recording {
        var item = Recording(title: title, startedAt: now.addingTimeInterval(-days * 86400 - 600), duration: 600, state: .sealed)
        item.endedAt = now.addingTimeInterval(-days * 86400)
        item.segments = [.init(start: 0, end: 5, speakerID: nil, source: .mic, text: "Bonjour")]
        item.transcriptState = .ready
        item.audioChunks = [AudioChunk(source: .mic, relativePath: "audio/\(item.id.uuidString.lowercased())/mic-000000.caf", start: 0, duration: 600)]
        return item
    }

    func testDefaultsToThirtyDaysAndReadsAStoredChoice() {
        XCTAssertEqual(InMemorySettings().value(.audioRetention), .oneMonth)
        XCTAssertEqual(InMemorySettings(["audio.retention": 0]).value(.audioRetention), .never)
        XCTAssertEqual(InMemorySettings(["audio.retention": 12]).value(.audioRetention), .oneMonth, "an unknown delay falls back to the default")
    }

    func testOnlySessionsPastTheirDelayAreDueOldestFirst() {
        let old = session(endedDaysAgo: 40, title: "old"), older = session(endedDaysAgo: 90, title: "older")
        let recent = session(endedDaysAgo: 10, title: "recent")
        XCTAssertEqual(AudioRetentionPolicy.due([recent, old, older], retention: .oneMonth, now: now).map(\.title), ["older", "old"])
        XCTAssertEqual(AudioRetentionPolicy.due([recent, old, older], retention: .never, now: now), [])
        XCTAssertEqual(AudioRetentionPolicy.expiry(of: recent, retention: .oneWeek), recent.endDate.addingTimeInterval(7 * 86400))
    }

    func testNeverBeforeTheSessionCanNoLongerResume() {
        let item = session(endedDaysAgo: 0.5)
        XCTAssertEqual(AudioRetentionPolicy.expiry(of: item, retention: .oneDay), item.endDate.addingTimeInterval(SessionResume.window))
        XCTAssertEqual(AudioRetentionPolicy.due([item], retention: .oneDay, now: now), [])
    }

    func testSkipsWhatHasNoAudioToEraseOrStillRecords() {
        var erased = session(endedDaysAgo: 60); erased.audioErasedAt = now
        var demo = session(endedDaysAgo: 60); demo.isDemo = true
        var recording = session(endedDaysAgo: 60); recording.state = .recording
        var silent = session(endedDaysAgo: 60); silent.audioChunks = []
        var untranscribed = session(endedDaysAgo: 60); untranscribed.transcriptState = .unavailable
        var failed = session(endedDaysAgo: 60); failed.transcriptState = .failed
        var heardNothing = session(endedDaysAgo: 60); heardNothing.segments = [.init(start: 0, end: 5, speakerID: nil, source: .mic, text: "  ")]
        XCTAssertEqual(AudioRetentionPolicy.due([erased, demo, recording, silent, untranscribed, failed, heardNothing], retention: .oneDay, now: now), [])
    }

    func testABlockedSessionWaitsForALaterPass() {
        let blocked = session(endedDaysAgo: 60, title: "blocked"), free = session(endedDaysAgo: 60, title: "free")
        XCTAssertEqual(AudioRetentionPolicy.due([blocked, free], retention: .oneMonth, now: now) { $0.id == blocked.id }.map(\.title), ["free"])
    }

    func testAnErasedSessionHasNoAudioToPlayOrCiteAndExportsAsPurged() throws {
        var item = session(endedDaysAgo: 60)
        XCTAssertTrue(item.hasAudio)
        item.audioErasedAt = now
        XCTAssertFalse(item.hasAudio)
        XCTAssertFalse(item.hasRecordingConsentAudio)
        let json = try SessionExporter.document(item, exportedAt: now)
        let audio = try XCTUnwrap(json["audio"] as? [String: Any])
        XCTAssertEqual(audio["state"] as? String, "purged")
        XCTAssertEqual(audio["purged_at"] as? String, now.ISO8601Format())
        let kept = try SessionExporter.document(session(endedDaysAgo: 1), exportedAt: now)
        XCTAssertNil((kept["audio"] as? [String: Any])?["purged_at"], "sessions with audio keep the bytes they were published with")
    }

    func testALateCaptureEditKeepsAnErasure() {
        let base = session(endedDaysAgo: 0.5)
        var remote = base; remote.audioErasedAt = now; remote.revision += 1
        var local = base; local.state = .recording
        XCTAssertEqual(Recording.merge(base: base, local: local, remote: remote).merged.audioErasedAt, now)
    }

    func testAnErasureMergesWithEditsMadeMeanwhile() {
        let base = session(endedDaysAgo: 60)
        var remote = base; remote.audioErasedAt = now; remote.revision += 1
        var local = base; local.notes = "édité"
        let (merged, conflicts) = Recording.merge(base: base, local: local, remote: remote)
        XCTAssertEqual(merged.audioErasedAt, now)
        XCTAssertEqual(merged.notes, "édité")
        XCTAssertTrue(conflicts.isEmpty)
    }

    func testHoldExplainsWhySessionsPastTheDelayStillKeepTheirAudio() {
        let recent = session(endedDaysAgo: 10)
        XCTAssertNil(AudioRetentionPolicy.hold(of: recent, retention: .oneMonth, now: now))

        let old = session(endedDaysAgo: 40)
        XCTAssertNil(AudioRetentionPolicy.hold(of: old, retention: .never, now: now))
        XCTAssertEqual(AudioRetentionPolicy.hold(of: old, retention: .oneMonth, now: now), .scheduled)
        XCTAssertEqual(AudioRetentionPolicy.hold(of: old, retention: .oneMonth, now: now, isProcessing: true), .processing)
        XCTAssertEqual(AudioRetentionPolicy.hold(of: old, retention: .oneMonth, now: now, isPlaying: true), .playing)
        XCTAssertEqual(AudioRetentionPolicy.hold(of: old, retention: .oneMonth, now: now, transcriptionFailed: true), .failedTranscription)

        var erased = old; erased.audioErasedAt = now
        XCTAssertNil(AudioRetentionPolicy.hold(of: erased, retention: .oneMonth, now: now))

        var failed = old; failed.transcriptState = .failed
        XCTAssertEqual(AudioRetentionPolicy.hold(of: failed, retention: .oneMonth, now: now), .failedTranscription)
        XCTAssertEqual(AudioRetentionPolicy.hold(of: failed, retention: .oneMonth, now: now, isProcessing: true), .processing)

        var untranscribed = old; untranscribed.transcriptState = .unavailable
        XCTAssertEqual(AudioRetentionPolicy.hold(of: untranscribed, retention: .oneMonth, now: now), .noTranscript)

        var empty = old; empty.segments = [.init(start: 0, end: 5, speakerID: nil, source: .mic, text: " ")]
        XCTAssertEqual(AudioRetentionPolicy.hold(of: empty, retention: .oneMonth, now: now), .emptyTranscript)

        var voices = old
        let unknown = Speaker(label: "Voix 1")
        var proposed = Speaker(label: "Alice", confirmed: false)
        proposed.proposedIdentity = VoiceMatch(personID: UUID(), score: 0.9, margin: 0.2, channel: .remote)
        let confirmed = Speaker(label: "Vous", confirmed: true)
        voices.speakers = [unknown, proposed, confirmed]
        voices.segments = [
            .init(start: 0, end: 5, speakerID: unknown.id, source: .mic, text: "Un"),
            .init(start: 5, end: 10, speakerID: proposed.id, source: .system, text: "Deux"),
            .init(start: 10, end: 15, speakerID: confirmed.id, source: .mic, text: "Trois")
        ]
        XCTAssertEqual(AudioRetentionPolicy.hold(of: voices, retention: .oneMonth, now: now), .voicesToName(2))
        XCTAssertEqual(AudioRetentionPolicy.hold(of: voices, retention: .oneMonth, now: now, isPlaying: true), .voicesToName(2))
    }

    func testPastDelayIgnoresTranscriptAndVoices() {
        var untranscribed = session(endedDaysAgo: 40); untranscribed.transcriptState = .unavailable
        XCTAssertTrue(AudioRetentionPolicy.isPastDelay(untranscribed, retention: .oneMonth, now: now))
        XCTAssertFalse(AudioRetentionPolicy.isPastDelay(untranscribed, retention: .threeMonths, now: now))
        XCTAssertFalse(AudioRetentionPolicy.isPastDelay(untranscribed, retention: .never, now: now))
        XCTAssertFalse(AudioRetentionPolicy.isPastDelay(session(endedDaysAgo: 10), retention: .oneMonth, now: now))
        var erased = untranscribed; erased.audioErasedAt = now
        XCTAssertFalse(AudioRetentionPolicy.isPastDelay(erased, retention: .oneMonth, now: now))
    }
}
