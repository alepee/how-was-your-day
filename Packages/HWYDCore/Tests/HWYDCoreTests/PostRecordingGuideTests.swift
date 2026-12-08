import XCTest
@testable import HWYDCore

final class PostRecordingGuideTests: XCTestCase {
    private func session(_ speakers: [Speaker] = [], text: String = "Bonjour", state: ArtifactState = .ready) -> Recording {
        let segment = TranscriptSegment(start: 0, end: 1, speakerID: speakers.first?.id, source: .mic, text: text)
        var item = Recording(title: "Réunion", speakers: speakers, segments: [segment])
        item.transcriptState = state
        return item
    }
    private func guide(_ item: Recording, _ transcription: PostRecordingGuide.Transcription = .idle, summary: PostRecordingGuide.Summary = .onRequest,
                       fresh: Bool = true, separatesVoices: Bool = true, voiceWork: PostRecordingGuide.VoiceWork? = nil) -> PostRecordingGuide? {
        PostRecordingGuide(recording: item, transcription: transcription, summary: summary, fresh: fresh, separatesVoices: separatesVoices,
                           voiceWork: voiceWork)
    }
    private func states(_ guide: PostRecordingGuide?) -> [PostRecordingGuide.Step: PostRecordingGuide.StepState] {
        Dictionary(uniqueKeysWithValues: (guide?.items ?? []).map { ($0.step, $0.state) })
    }

    func testRunningTranscriptionShowsItsShareAndTheStepsLeft() throws {
        let item = session(state: .pending)
        let shown = try XCTUnwrap(guide(item, .running(TranscriptionProgress(step: .transcription, fraction: 0.42)), summary: .automatic))
        XCTAssertEqual(shown.headline, .processing(.transcription, fraction: 0.42))
        XCTAssertEqual(shown.items.map(\.step), [.cleanup, .transcription, .voices, .summary])
        XCTAssertEqual(states(shown), [.cleanup: .done, .transcription: .current(fraction: 0.42), .voices: .pending, .summary: .pending])
    }
    func testRunBeforeItsFirstReportStartsWithTheCleanup() {
        let shown = guide(session(state: .pending), .running(nil))
        XCTAssertEqual(shown?.headline, .processing(.cleanup, fraction: nil))
        XCTAssertEqual(states(shown)[.cleanup], .current(fraction: nil))
    }
    func testOnlyTheStepsThatWillHappenAreShown() {
        let shown = guide(session(state: .pending), .running(nil), summary: .unavailable, separatesVoices: false)
        XCTAssertEqual(shown?.items.map(\.step), [.cleanup, .transcription])
    }
    func testWaitingNamesTheSessionProcessedFirst() {
        let other = UUID()
        let shown = guide(session(state: .unavailable), .queued(behind: "Point produit", sessionID: other))
        XCTAssertEqual(shown?.headline, .waiting(behind: "Point produit", sessionID: other))
        XCTAssertTrue(shown?.items.allSatisfy { $0.state == .pending } ?? false)
    }
    func testFailureMarksTheStepItStoppedAt() {
        let shown = guide(session(state: .failed), .failed(at: .voices, detail: "Le helper a échoué."))
        XCTAssertEqual(shown?.headline, .failed(detail: "Le helper a échoué."))
        XCTAssertEqual(states(shown)[.transcription], .done)
        XCTAssertEqual(states(shown)[.voices], .failed)
        XCTAssertTrue(shown?.failed ?? false)
    }
    func testFailureFromAnEarlierLaunchStaysWithoutItsCause() {
        let shown = guide(session(state: .failed), fresh: false)
        XCTAssertEqual(shown?.headline, .failed(detail: nil))
        XCTAssertEqual(states(shown)[.transcription], .failed)
    }
    func testCancelledOffersToStartAgain() {
        XCTAssertEqual(guide(session(state: .failed), .cancelled(at: .transcription))?.headline, .cancelled)
    }
    func testReadyTranscriptIsFollowedOnlyWhileFresh() {
        XCTAssertEqual(guide(session())?.headline, .transcriptReady(canSummarize: true))
        XCTAssertNil(guide(session(), fresh: false))
    }
    func testNoGuideOnceTheSummaryExists() {
        var item = session([Speaker(label: "Alice", confirmed: true)]); item.summary = "Faite"
        XCTAssertNil(guide(item, summary: .automatic))
        XCTAssertNil(guide(item, summary: .onRequest))
    }
    func testAutomaticSummaryWaitsForTheVoicesToBeNamed() {
        let shown = guide(session([Speaker(label: "Voix 1"), Speaker(label: "Voix 2")]), summary: .automatic)
        XCTAssertEqual(shown?.headline, .voicesToName(2))
        XCTAssertEqual(states(shown)[.summary], .pending)
        XCTAssertEqual(shown?.voiceCount, 2)
        XCTAssertEqual(guide(session([Speaker(label: "Alice", confirmed: true)]), summary: .automatic)?.headline, .summaryUpcoming)
    }
    func testMemorizingVoicesRunsTheVoiceStepAgainBeforeTheSummary() {
        let named = session([Speaker(label: "Romain", confirmed: true)])
        let shown = guide(named, summary: .queued, voiceWork: .memorizing(person: "Romain", count: 1))
        XCTAssertEqual(shown?.headline, .voiceWork(.memorizing(person: "Romain", count: 1)))
        XCTAssertEqual(states(shown), [.cleanup: .done, .transcription: .done, .voices: .current(fraction: nil), .summary: .pending])
        XCTAssertEqual(guide(named, summary: .automatic, voiceWork: .recognizing)?.headline, .voiceWork(.recognizing))
    }
    func testVoiceWorkAfterTheSummaryIsNotFollowed() {
        var item = session([Speaker(label: "Romain", confirmed: true)]); item.summary = "Faite"
        XCTAssertNil(guide(item, summary: .automatic, voiceWork: .memorizing(person: "Romain", count: 1)))
    }
    func testSummaryBeingWritten() {
        let shown = guide(session(), summary: .running)
        XCTAssertEqual(shown?.headline, .summarizing)
        XCTAssertEqual(states(shown)[.summary], .current(fraction: nil))
    }
    func testNoSpeechIsAResultNotAFailure() {
        let shown = guide(session(text: "  ", state: .ready), summary: .automatic)
        XCTAssertEqual(shown?.headline, .noSpeech)
        XCTAssertEqual(shown?.items.map(\.step), [.cleanup, .transcription])
        XCTAssertFalse(shown?.failed ?? true)
    }
    func testNothingWhileRecordingOrForExamples() {
        var recording = session(); recording.state = .recording
        XCTAssertNil(guide(recording, .running(nil)))
        var demo = session(); demo.isDemo = true
        XCTAssertNil(guide(demo))
    }
    func testProgressIsClamped() {
        XCTAssertEqual(TranscriptionProgress(step: .transcription, fraction: 1.4).fraction, 1)
        XCTAssertEqual(TranscriptionProgress(step: .transcription, fraction: -1).fraction, 0)
    }
}
