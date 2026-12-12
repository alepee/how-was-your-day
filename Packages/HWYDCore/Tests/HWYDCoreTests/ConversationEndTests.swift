import XCTest
@testable import HWYDCore

private let gather = ConversationApp(id: "com.gather.GatherV2", name: "Gather")
private let chrome = ConversationApp(id: "com.google.Chrome", name: "Google Chrome")
private let handy = ConversationApp(id: "com.pais.handy", name: "Handy")

private func microphone(_ app: ConversationApp) -> AppAudioActivity { AppAudioActivity(app: app, readsMicrophone: true, playsAudio: false) }
private func sound(_ app: ConversationApp) -> AppAudioActivity { AppAudioActivity(app: app, readsMicrophone: false, playsAudio: true) }
private func inCall(_ app: ConversationApp) -> AppAudioActivity { AppAudioActivity(app: app, readsMicrophone: true, playsAudio: true) }

final class ConversationEndWatchTests: XCTestCase {
    private var watch = ConversationEndWatch(policy: ConversationEndPolicy(settle: 8, quiet: 60, countdown: 120))

    /// Gather held a call from 0 to 100, then went quiet.
    private func call(until end: TimeInterval = 100) {
        watch.observe([inCall(gather)], at: 0)
        watch.observe([], at: end)
    }

    func testCallThatWentQuietIsAskedAboutThenStopped() {
        call()
        XCTAssertEqual(watch.check(at: 159.9), .none)
        XCTAssertEqual(watch.check(at: 160), .ask(app: gather, quiet: 60))
        XCTAssertEqual(watch.check(at: 279.9), .none)
        XCTAssertEqual(watch.check(at: 280), .stop(app: gather))
    }

    func testBrowserThatReleasesTheMicrophoneButKeepsPlayingEndedItsCall() {
        watch.observe([inCall(chrome)], at: 0)
        watch.observe([sound(chrome)], at: 20)
        XCTAssertEqual(watch.check(at: 79), .none)
        XCTAssertEqual(watch.check(at: 80), .ask(app: chrome, quiet: 60))
    }

    func testMeetingAppThatKeepsTheMicrophoneWhileMutedStaysInItsCall() {
        watch.observe([inCall(chrome)], at: 0)
        XCTAssertEqual(watch.check(at: 2_000), .none)
    }

    func testShortBreakDoesNotCount() {
        watch.observe([inCall(gather)], at: 0)
        watch.observe([microphone(gather)], at: 50)
        watch.observe([inCall(gather)], at: 50.1)
        XCTAssertEqual(watch.check(at: 115), .none)
    }

    func testAppComingBackWithdrawsTheQuestion() {
        call()
        _ = watch.check(at: 160)
        watch.observe([inCall(gather)], at: 170)
        XCTAssertEqual(watch.check(at: 170), .withdraw)
        XCTAssertEqual(watch.check(at: 400), .none)
        watch.observe([], at: 400)
        XCTAssertEqual(watch.check(at: 460), .ask(app: gather, quiet: 60))
    }

    func testNotYetStaysSilentUntilTheAppComesBack() {
        call()
        _ = watch.check(at: 160)
        watch.keep()
        XCTAssertEqual(watch.check(at: 5_000), .none)
        watch.observe([inCall(gather)], at: 5_000)
        watch.observe([], at: 5_010)
        XCTAssertEqual(watch.check(at: 5_070), .ask(app: gather, quiet: 60))
    }

    func testWithoutACallNothingIsAsked() {
        XCTAssertEqual(watch.check(at: 10_000), .none)
        watch.observe([sound(chrome)], at: 10_000)
        watch.observe([], at: 10_010)
        XCTAssertEqual(watch.check(at: 20_000), .none, "An app that only played was never in a call")
        watch.observe([microphone(gather)], at: 20_000)
        watch.observe([], at: 20_100)
        XCTAssertEqual(watch.check(at: 30_000), .none, "Nor an app that only read the microphone")
    }

    func testShortDictationIsNotACall() {
        watch.observe([inCall(handy)], at: 0)
        watch.observe([], at: 3)
        XCTAssertEqual(watch.check(at: 1_000), .none)
    }

    func testDictationAfterTheCallNeitherWithdrawsNorAsksAgain() {
        call()
        _ = watch.check(at: 160)
        watch.observe([inCall(handy)], at: 170)
        XCTAssertEqual(watch.check(at: 171), .none, "The question stands")
        watch.observe([], at: 173)
        watch.keep()
        watch.observe([inCall(handy)], at: 200)
        watch.observe([], at: 203)
        XCTAssertEqual(watch.check(at: 1_000), .none, "« Pas encore » holds until a call comes back")
    }

    func testCallJoinedLaterIsFollowed() {
        XCTAssertEqual(watch.check(at: 500), .none)
        watch.observe([inCall(chrome)], at: 500)
        XCTAssertEqual(watch.check(at: 520), .none)
        watch.observe([], at: 600)
        XCTAssertEqual(watch.check(at: 660), .ask(app: chrome, quiet: 60))
    }

    func testEveryCallMustBeOver() {
        watch.observe([inCall(gather), inCall(chrome)], at: 0)
        watch.observe([inCall(chrome)], at: 100)
        XCTAssertEqual(watch.check(at: 1_000), .none)
        watch.observe([], at: 1_000)
        XCTAssertEqual(watch.check(at: 1_060), .ask(app: chrome, quiet: 60), "The call that ended last is named")
    }

    func testSpeechCountsTheTimeOutOfTheCallAgain() {
        call()
        XCTAssertEqual(watch.check(at: 160), .ask(app: gather, quiet: 60))
        watch.heard(at: 170)
        XCTAssertEqual(watch.check(at: 229), .none)
        XCTAssertEqual(watch.check(at: 230), .ask(app: gather, quiet: 60))
    }

    func testResumingCountsTheQuietTimeAgain() {
        call()
        watch.reset(at: 1_000)
        XCTAssertEqual(watch.check(at: 1_059), .none)
        XCTAssertEqual(watch.check(at: 1_060), .ask(app: gather, quiet: 60))
    }
}

@MainActor
final class CaptureConversationEndTests: XCTestCase {
    private var time: TimeInterval = 100
    private let notifier = RecordingNotifier()
    private let settings = InMemorySettings()
    private let chunk = AudioChunk(source: .mic, relativePath: "audio/x/mic-000000.caf", start: 0, duration: 5)

    private func session() -> CaptureSession {
        let session = CaptureSession(notifier: notifier, transcribe: { _ in .accepted }, now: { [unowned self] in time }, settings: { [unowned self] in settings })
        session.inactivityPolicy = InactivityPolicy(silence: 1_000, countdown: 5)
        session.conversationEndPolicy = ConversationEndPolicy(settle: 2, quiet: 10, countdown: 5)
        return session
    }
    private func start(_ capture: CaptureSession, simulated: Bool = false) async throws -> UUID {
        let device = SimulatedCapture(animatesLevels: false, simulated: simulated, detectsSpeech: true, audio: CapturedAudio(chunks: [chunk]))
        let id = try await capture.start(CaptureRequest(), with: device, in: SessionLibrary(volatile: []))
        return try XCTUnwrap(id)
    }
    private func run(_ capture: CaptureSession, for seconds: TimeInterval, session id: UUID) {
        for _ in 0..<Int((seconds * 5).rounded()) { time += 0.2; capture.handle(.levels(mic: 0.3, system: 0), session: id) }
    }
    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<10_000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
        XCTAssertTrue(condition(), "condition not met in time", file: file, line: line)
    }

    func testCallHeldBeforeTheCaptureIsAskedAboutOnceOverThenStopsIt() async throws {
        let capture = session()
        var endings: [CaptureEnding] = []
        capture.onEnd = { endings.append($0) }
        capture.observe([inCall(gather)])
        let id = try await start(capture)
        run(capture, for: 30, session: id)
        XCTAssertNil(capture.inactivity)
        capture.observe([])
        run(capture, for: 9.6, session: id)
        XCTAssertNil(capture.inactivity)
        run(capture, for: 0.6, session: id)
        let prompt = try XCTUnwrap(capture.inactivity)
        XCTAssertEqual(prompt.app, "Gather")
        run(capture, for: 5.4, session: id)
        await waitUntil { capture.phase == .idle }
        XCTAssertEqual(endings.first?.cause, .conversationEnded(app: "Gather"))
        XCTAssertTrue(notifier.messages.contains("Enregistrement arrêté : l’appel dans Gather semble terminé."), "\(notifier.messages)")
    }

    func testSpeechWithdrawsTheQuestionAboutTheCall() async throws {
        let capture = session()
        capture.observe([inCall(gather)])
        let id = try await start(capture)
        run(capture, for: 5, session: id)
        capture.observe([])
        run(capture, for: 10.2, session: id)
        XCTAssertEqual(capture.inactivity?.app, "Gather")
        capture.handle(.speech, session: id)
        XCTAssertNil(capture.inactivity, "People still talk: the recording goes on")
        run(capture, for: 9.6, session: id)
        XCTAssertNil(capture.inactivity)
        run(capture, for: 0.6, session: id)
        XCTAssertEqual(capture.inactivity?.app, "Gather", "Asked again once nobody spoke for the same time")
    }

    func testSpeechJustBeforeTheStopRunsKeepsRecording() async throws {
        let capture = session()
        capture.observe([inCall(gather)])
        let id = try await start(capture)
        run(capture, for: 5, session: id)
        capture.observe([])
        run(capture, for: 10.2, session: id)
        XCTAssertEqual(capture.inactivity?.app, "Gather")
        // The countdown runs out and the stop is decided; speech comes before it runs.
        run(capture, for: 5.2, session: id)
        capture.handle(.speech, session: id)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(capture.phase, .recording(id), "The question no longer stood when the stop ran")
    }

    func testNotYetJustBeforeTheStopRunsKeepsRecording() async throws {
        let capture = session()
        capture.observe([inCall(gather)])
        let id = try await start(capture)
        run(capture, for: 5, session: id)
        capture.observe([])
        run(capture, for: 15.4, session: id)
        capture.keepRecording()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(capture.phase, .recording(id))
    }

    func testCallHeldAndEndedDuringAPauseIsNotFollowed() async throws {
        let capture = session()
        let id = try await start(capture)
        run(capture, for: 5, session: id)
        await capture.pause()
        capture.observe([inCall(chrome)])
        time += 30
        capture.observe([])
        time += 30
        await capture.resume()
        run(capture, for: 60, session: id)
        XCTAssertNil(capture.inactivity)
        XCTAssertEqual(capture.phase, .recording(id))
    }

    func testDictationDuringARoomMeetingIsNeverAskedAbout() async throws {
        let capture = session()
        let id = try await start(capture)
        capture.observe([microphone(handy)])
        run(capture, for: 30, session: id)
        capture.observe([])
        run(capture, for: 60, session: id)
        XCTAssertNil(capture.inactivity)
        XCTAssertEqual(capture.phase, .recording(id))
    }

    func testNotYetKeepsRecordingAfterTheCall() async throws {
        let capture = session()
        capture.observe([inCall(gather)])
        let id = try await start(capture)
        run(capture, for: 5, session: id)
        capture.observe([])
        run(capture, for: 10, session: id)
        capture.keepRecording()
        XCTAssertNil(capture.inactivity)
        run(capture, for: 60, session: id)
        XCTAssertNil(capture.inactivity)
        XCTAssertEqual(capture.phase, .recording(id))
    }

    func testOneQuestionAtATime() async throws {
        let capture = session()
        capture.inactivityPolicy = InactivityPolicy(silence: 12, countdown: 100)
        capture.observe([inCall(gather)])
        let id = try await start(capture)
        run(capture, for: 5, session: id)
        capture.observe([])
        run(capture, for: 7, session: id)
        let silence = try XCTUnwrap(capture.inactivity)
        XCTAssertNil(silence.app)
        run(capture, for: 30, session: id)
        XCTAssertEqual(capture.inactivity, silence, "The call is not asked about while the silence question waits")
    }

    func testPauseIsNotCounted() async throws {
        let capture = session()
        capture.observe([inCall(gather)])
        let id = try await start(capture)
        run(capture, for: 5, session: id)
        capture.observe([])
        await capture.pause()
        time += 600
        await capture.resume()
        run(capture, for: 9.6, session: id)
        XCTAssertNil(capture.inactivity)
        run(capture, for: 0.6, session: id)
        XCTAssertEqual(capture.inactivity?.app, "Gather")
    }

    func testTheSilenceSettingLeavesTheCallQuestion() async throws {
        let capture = session()
        settings.set(false, for: .inactivityStop)
        capture.observe([inCall(gather)])
        let id = try await start(capture)
        run(capture, for: 5, session: id)
        capture.observe([])
        run(capture, for: 10.2, session: id)
        XCTAssertEqual(capture.inactivity?.app, "Gather")
    }

    func testTheSettingTurnsItOff() async throws {
        let capture = session()
        settings.set(false, for: .endOfCallStop)
        capture.observe([inCall(gather)])
        let id = try await start(capture)
        run(capture, for: 5, session: id)
        capture.observe([])
        run(capture, for: 60, session: id)
        XCTAssertNil(capture.inactivity)
        XCTAssertEqual(capture.phase, .recording(id))
    }

    func testASimulationIsNeverAsked() async throws {
        let capture = session()
        capture.observe([inCall(gather)])
        let id = try await start(capture, simulated: true)
        run(capture, for: 5, session: id)
        capture.observe([])
        run(capture, for: 60, session: id)
        XCTAssertNil(capture.inactivity)
    }
}
