import Combine
import XCTest
@testable import HWYDCore

private let gather = ConversationApp(id: "com.gather.GatherV2", name: "Gather")
private let chrome = ConversationApp(id: "com.google.Chrome", name: "Google Chrome")
private let handy = ConversationApp(id: "com.pais.handy", name: "Handy")

private func microphone(_ app: ConversationApp) -> AppAudioActivity { AppAudioActivity(app: app, readsMicrophone: true, playsAudio: false) }
private func sound(_ app: ConversationApp) -> AppAudioActivity { AppAudioActivity(app: app, readsMicrophone: false, playsAudio: true) }
private func call(_ app: ConversationApp) -> AppAudioActivity { AppAudioActivity(app: app, readsMicrophone: true, playsAudio: true) }

final class ConversationAppTests: XCTestCase {
    func testHelperBelongsToTheOutermostApp() {
        XCTAssertEqual(ConversationApp.bundlePath(ofExecutable: "/Applications/GatherV2.app/Contents/Frameworks/GatherV2 Helper.app/Contents/MacOS/GatherV2 Helper"),
                       "/Applications/GatherV2.app")
        XCTAssertEqual(ConversationApp.bundlePath(ofExecutable: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/158.0.8127.38/Helpers/Google Chrome Helper (Aperitif).app/Contents/MacOS/Google Chrome Helper (Aperitif)"),
                       "/Applications/Google Chrome.app")
    }

    func testAppExecutableBelongsToItsBundle() {
        XCTAssertEqual(ConversationApp.bundlePath(ofExecutable: "/Applications/Handy.app/Contents/MacOS/handy"), "/Applications/Handy.app")
    }

    func testServiceReadsTheMicrophoneForAnotherProcess() {
        XCTAssertTrue(ConversationApp.isService(executable: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU"))
        XCTAssertFalse(ConversationApp.isService(executable: "/usr/bin/afplay"), "A tool run from a terminal is not the terminal's conversation")
        XCTAssertFalse(ConversationApp.isService(executable: "/usr/libexec/avconferenced"))
    }

    func testCommandLineToolHasNoApp() {
        XCTAssertNil(ConversationApp.bundlePath(ofExecutable: "/usr/bin/afplay"))
        XCTAssertNil(ConversationApp.bundlePath(ofExecutable: "/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd"))
    }
}

final class ConversationStartWatchTests: XCTestCase {
    private var watch = ConversationStartWatch(policy: ConversationStartPolicy(settle: 8, release: 60))

    func testCallHeldLongEnoughIsProposed() {
        XCTAssertNil(watch.observe([call(gather)], capturing: false, now: 0))
        XCTAssertNil(watch.observe([call(gather)], capturing: false, now: 7.9))
        XCTAssertEqual(watch.observe([call(gather)], capturing: false, now: 8), gather)
    }

    func testMicrophoneWithoutSoundIsNotACall() {
        XCTAssertNil(watch.observe([microphone(handy)], capturing: false, now: 0))
        XCTAssertNil(watch.observe([microphone(handy)], capturing: false, now: 60), "A long dictation plays nothing")
        XCTAssertFalse(watch.isTracking)
    }

    func testDictationWithAShortSoundIsNotProposed() {
        _ = watch.observe([microphone(handy)], capturing: false, now: 0)
        XCTAssertNil(watch.observe([call(handy)], capturing: false, now: 10), "The sound played when the dictation starts")
        XCTAssertNil(watch.observe([microphone(handy)], capturing: false, now: 12))
        XCTAssertNil(watch.observe([call(handy)], capturing: false, now: 30))
        XCTAssertNil(watch.observe([sound(handy)], capturing: false, now: 32))
    }

    func testMusicInOneAppAndDictationInAnotherAreNotACall() {
        XCTAssertNil(watch.observe([sound(chrome), microphone(handy)], capturing: false, now: 0))
        XCTAssertNil(watch.observe([sound(chrome), microphone(handy)], capturing: false, now: 30))
    }

    func testTwoShortCallsDoNotAddUp() {
        _ = watch.observe([call(gather)], capturing: false, now: 0)
        _ = watch.observe([sound(gather)], capturing: false, now: 5)
        XCTAssertNil(watch.observe([call(gather)], capturing: false, now: 6))
        XCTAssertNil(watch.observe([call(gather)], capturing: false, now: 10), "Four seconds since the call started again")
    }

    func testProposalStandsWhileTheCallBreaksShortly() {
        _ = watch.observe([call(gather)], capturing: false, now: 0)
        _ = watch.observe([call(gather)], capturing: false, now: 8)
        XCTAssertEqual(watch.observe([sound(gather)], capturing: false, now: 30), gather)
    }

    func testAnsweredProposalDoesNotComeBackWithinTheSameCall() {
        _ = watch.observe([call(gather)], capturing: false, now: 0)
        _ = watch.observe([call(gather)], capturing: false, now: 8)
        watch.dismiss()
        XCTAssertNil(watch.observe([sound(gather)], capturing: false, now: 20))
        XCTAssertNil(watch.observe([call(gather)], capturing: false, now: 40))
        XCTAssertNil(watch.observe([call(gather)], capturing: false, now: 100))
    }

    func testBrowserThatReleasesTheMicrophoneButKeepsPlayingEndsItsCall() {
        _ = watch.observe([call(chrome)], capturing: false, now: 0)
        _ = watch.observe([call(chrome)], capturing: false, now: 8)
        watch.dismiss()
        XCTAssertNil(watch.observe([sound(chrome)], capturing: false, now: 10))
        XCTAssertNil(watch.observe([sound(chrome)], capturing: false, now: 70))
        XCTAssertFalse(watch.isTracking, "A minute without the microphone: the call is over, even though the browser plays")
        XCTAssertNil(watch.observe([call(chrome)], capturing: false, now: 100))
        XCTAssertEqual(watch.observe([call(chrome)], capturing: false, now: 108), chrome, "The next meeting is proposed")
    }

    func testUnansweredProposalIsWithdrawnOnceTheCallIsOver() {
        _ = watch.observe([call(gather)], capturing: false, now: 0)
        _ = watch.observe([call(gather)], capturing: false, now: 8)
        XCTAssertEqual(watch.observe([], capturing: false, now: 10), gather)
        XCTAssertEqual(watch.observe([], capturing: false, now: 69), gather)
        XCTAssertNil(watch.observe([], capturing: false, now: 70))
        XCTAssertFalse(watch.isTracking)
    }

    func testNothingIsProposedDuringACapture() {
        XCTAssertNil(watch.observe([call(gather)], capturing: true, now: 0))
        XCTAssertNil(watch.observe([call(gather)], capturing: true, now: 30))
    }

    func testCallRecordedOnceIsNotProposedAfterTheCapture() {
        _ = watch.observe([call(gather)], capturing: true, now: 0)
        XCTAssertNil(watch.observe([call(gather)], capturing: false, now: 30))
        XCTAssertNil(watch.observe([call(gather)], capturing: false, now: 60))
    }

    func testCaptureWithdrawsTheProposal() {
        _ = watch.observe([call(gather)], capturing: false, now: 0)
        _ = watch.observe([call(gather)], capturing: false, now: 8)
        XCTAssertNil(watch.observe([call(gather)], capturing: true, now: 9))
        XCTAssertNil(watch.observe([call(gather)], capturing: false, now: 20))
    }

    func testOneProposalAtATime() {
        _ = watch.observe([call(gather)], capturing: false, now: 0)
        _ = watch.observe([call(gather), call(chrome)], capturing: false, now: 8)
        XCTAssertEqual(watch.observe([call(gather), call(chrome)], capturing: false, now: 20), gather)
        watch.dismiss()
        XCTAssertEqual(watch.observe([call(gather), call(chrome)], capturing: false, now: 21), chrome)
    }

    func testTracksWhileAnAppIsInACall() {
        XCTAssertFalse(watch.isTracking)
        _ = watch.observe([call(gather)], capturing: false, now: 0)
        XCTAssertTrue(watch.isTracking)
        _ = watch.observe([], capturing: false, now: 3)
        XCTAssertTrue(watch.isTracking)
        _ = watch.observe([], capturing: false, now: 63)
        XCTAssertFalse(watch.isTracking)
    }
}

final class DictationAppTests: XCTestCase {
    func testKnownDictationToolsAreRecognized() {
        XCTAssertTrue(handy.isDictation)
        XCTAssertTrue(ConversationApp(id: "/Applications/Superwhisper.app", name: "superwhisper").isDictation, "Matched on the name without a bundle identifier")
        XCTAssertFalse(gather.isDictation)
        XCTAssertFalse(chrome.isDictation)
    }
}

@MainActor
final class ConversationDetectorTests: XCTestCase {
    private var time: TimeInterval = 100
    private let activity = FixedAudioActivity()

    private func detector() -> ConversationDetector {
        ConversationDetector(activity: activity, policy: ConversationStartPolicy(settle: 8, release: 60), now: { [unowned self] in time })
    }

    func testProposesTheAppHoldingTheMicrophone() {
        let detector = detector()
        activity.report([call(gather)])
        XCTAssertNil(detector.proposal)
        XCTAssertEqual(activity.attention, .closely)
        time += 8
        activity.report([call(gather)])
        XCTAssertEqual(detector.proposal?.app, gather)
    }

    func testSameProposalIsNotPublishedAgain() {
        let detector = detector()
        var published: [ConversationProposal?] = []
        let changes = detector.$proposal.dropFirst().sink { published.append($0) }
        activity.report([call(gather)])
        time += 8
        activity.report([call(gather)])
        time += 2
        activity.report([call(gather)])
        XCTAssertEqual(published.count, 1)
        changes.cancel()
    }

    func testAnsweringWithdrawsTheProposal() {
        let detector = detector()
        activity.report([call(gather)])
        time += 8
        activity.report([call(gather)])
        detector.answer()
        XCTAssertNil(detector.proposal)
        time += 2
        activity.report([call(gather)])
        XCTAssertNil(detector.proposal)
    }

    func testCaptureWithdrawsTheProposalAtOnce() {
        let detector = detector()
        activity.report([call(gather)])
        time += 8
        activity.report([call(gather)])
        detector.isCapturing = true
        XCTAssertNil(detector.proposal)
    }

    func testTurnedOffProposesNothingAndStopsWatching() {
        let detector = detector()
        activity.report([call(gather)])
        time += 8
        activity.report([call(gather)])
        detector.isEnabled = false
        XCTAssertNil(detector.proposal)
        XCTAssertEqual(activity.attention, .off)
        time += 10
        activity.report([call(gather)])
        XCTAssertNil(detector.proposal)
    }

    func testStartedOffLooksAtNothing() {
        let detector = ConversationDetector(activity: activity, enabled: false, now: { [unowned self] in time })
        XCTAssertEqual(activity.attention, .off)
        activity.report([call(gather)])
        time += 8
        activity.report([call(gather)])
        XCTAssertNil(detector.proposal)
    }

    func testTurnedOnAgainStartsFromScratch() {
        let detector = detector()
        detector.isEnabled = false
        activity.report([call(gather)])
        time += 30
        detector.isEnabled = true
        activity.report([call(gather)])
        XCTAssertNil(detector.proposal, "The eight seconds count from the moment detection is on")
        time += 8
        activity.report([call(gather)])
        XCTAssertEqual(detector.proposal?.app, gather)
    }

    func testPublishesWhatTheLookedAtAppsDo() {
        let detector = detector()
        detector.ignored = [chrome.id]
        activity.report([call(chrome), microphone(handy), sound(gather)])
        XCTAssertEqual(detector.looked, [sound(gather)], "Ignored apps and dictation tools are left out")
        detector.isEnabled = false
        XCTAssertEqual(detector.looked, [])
    }

    func testIgnoredAppIsNeverProposed() {
        let detector = detector()
        detector.ignored = [chrome.id]
        activity.report([call(chrome)])
        XCTAssertEqual(activity.attention, .changes, "Nothing to follow")
        time += 8
        activity.report([call(chrome), call(gather)])
        XCTAssertNil(detector.proposal)
        time += 8
        activity.report([call(chrome), call(gather)])
        XCTAssertEqual(detector.proposal?.app, gather)
    }

    func testIgnoringTheProposedAppWithdrawsTheProposal() {
        let detector = detector()
        activity.report([call(gather)])
        time += 8
        activity.report([call(gather)])
        detector.ignored = [gather.id]
        XCTAssertNil(detector.proposal)
        XCTAssertEqual(activity.attention, .changes)
    }

    func testAppNoLongerIgnoredIsProposedOnceItHeldTheMicrophone() {
        let detector = detector()
        detector.ignored = [gather.id]
        activity.report([call(gather)])
        time += 30
        detector.ignored = []
        XCTAssertNil(detector.proposal, "The eight seconds count from the moment the app is looked at")
        time += 8
        activity.report([call(gather)])
        XCTAssertEqual(detector.proposal?.app, gather)
    }

    func testIgnoredAppThatPlaysIsNotRead() {
        let detector = detector()
        detector.ignored = [chrome.id]
        activity.report([sound(chrome)])
        XCTAssertEqual(activity.attention, .changes)
        XCTAssertNil(detector.proposal)
    }

    func testLooksNowAndThenWhileAnAppOnlyPlays() {
        let detector = detector()
        activity.report([sound(chrome)])
        XCTAssertEqual(activity.attention, .occasionally, "A playing app that opens the microphone may not be reported")
        XCTAssertNil(detector.proposal)
        activity.report([microphone(gather)])
        XCTAssertEqual(activity.attention, .occasionally, "An app reading the microphone may start playing unreported")
        activity.report([])
        XCTAssertEqual(activity.attention, .changes)
    }

    func testDictationToolIsNeverLookedAt() {
        let detector = detector()
        activity.report([call(handy)])
        time += 30
        activity.report([call(handy)])
        XCTAssertNil(detector.proposal)
        XCTAssertEqual(activity.attention, .changes)
    }

    func testCaptureFollowsCallsEvenWhenNothingIsProposed() {
        let detector = ConversationDetector(activity: activity, enabled: false, now: { [unowned self] in time })
        detector.followsCalls = true
        XCTAssertEqual(activity.attention, .off, "No capture: nothing to follow")
        detector.isCapturing = true
        activity.report([call(gather)])
        XCTAssertEqual(detector.looked, [call(gather)])
        XCTAssertEqual(activity.attention, .closely)
        XCTAssertNil(detector.proposal)
        detector.isCapturing = false
        XCTAssertEqual(activity.attention, .off)
        XCTAssertEqual(detector.looked, [])
    }

    func testTurningOffersOffDuringACaptureKeepsFollowingTheCall() {
        let detector = detector()
        detector.followsCalls = true
        detector.isCapturing = true
        activity.report([call(gather)])
        detector.isEnabled = false
        XCTAssertEqual(detector.looked, [call(gather)], "An empty reading would look like the end of the call")
        XCTAssertEqual(activity.attention, .closely)
        detector.isEnabled = true
        XCTAssertEqual(detector.looked, [call(gather)])
    }

    func testHelpersThatReadAndPlayApartHoldACallTogether() {
        let detector = detector()
        activity.report([microphone(chrome), sound(chrome)])
        XCTAssertEqual(detector.looked, [call(chrome)])
        time += 8
        activity.report([microphone(chrome), sound(chrome)])
        XCTAssertEqual(detector.proposal?.app, chrome)
    }

    func testStopsWatchingCloselyOnceTheCallIsOverAndTheAppStillPlays() {
        let detector = detector()
        activity.report([call(chrome)])
        time += 8
        activity.report([call(chrome)])
        detector.answer()
        activity.report([sound(chrome)])
        XCTAssertEqual(activity.attention, .closely)
        time += 60
        activity.report([sound(chrome)])
        XCTAssertEqual(activity.attention, .occasionally)
    }

    func testStopsWatchingCloselyOnceEveryAppIsQuiet() {
        let detector = detector()
        activity.report([call(gather)])
        XCTAssertEqual(activity.attention, .closely)
        time += 3
        activity.report([])
        time += 60
        activity.report([])
        XCTAssertEqual(activity.attention, .changes)
        XCTAssertNil(detector.proposal)
    }
}

final class ConversationAnswerTests: XCTestCase {
    private let meetings = ["Point produit", "1:1", "Revue", "Démo"].map {
        CalendarContext(id: $0, title: $0, start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 3600), calendarTitle: "Travail")
    }
    func testAClickAsksAmongTheMeetingsUnderWayAtTheClick() {
        XCTAssertEqual(ConversationAnswer(action: ConversationAnswer.click, shown: meetings, underWay: []), .record(nil, reveal: true))
        XCTAssertEqual(ConversationAnswer(action: ConversationAnswer.click, shown: [], underWay: Array(meetings.prefix(1))), .choose(Array(meetings.prefix(1))))
        XCTAssertEqual(ConversationAnswer(action: ConversationAnswer.click, shown: Array(meetings.prefix(1)), underWay: meetings), .choose(meetings))
    }
    func testEachOfferedMeetingIsAnsweredByItsIdentifierAndRecordsInTheBackground() {
        let offered = ConversationAnswer.offered(meetings)
        XCTAssertEqual(offered.map(\.title), ["Point produit", "1:1", "Revue"])
        for meeting in offered {
            XCTAssertEqual(ConversationAnswer(action: ConversationAnswer.recordAction(meeting), shown: meetings, underWay: []), .record(meeting, reveal: false))
        }
        XCTAssertEqual(ConversationAnswer(action: ConversationAnswer.recordAction(meetings[3]), shown: meetings, underWay: meetings), .none)
        XCTAssertEqual(ConversationAnswer(action: ConversationAnswer.recordAction(meetings[0]), shown: Array(meetings.dropFirst()), underWay: meetings), .none)
        XCTAssertEqual(ConversationAnswer(action: "record", shown: meetings, underWay: meetings), .record(nil, reveal: false))
    }
    func testDeclineIgnoreAndUnknownAnswers() {
        XCTAssertEqual(ConversationAnswer(action: "decline", shown: meetings, underWay: meetings), .decline)
        XCTAssertEqual(ConversationAnswer(action: ConversationAnswer.dismiss, shown: meetings, underWay: meetings), .decline)
        XCTAssertEqual(ConversationAnswer(action: "ignore", shown: meetings, underWay: meetings), .ignore)
        XCTAssertEqual(ConversationAnswer(action: "other", shown: meetings, underWay: meetings), .none)
    }
}
