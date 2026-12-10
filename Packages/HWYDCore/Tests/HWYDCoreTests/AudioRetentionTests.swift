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
}
