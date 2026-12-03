import Combine
import XCTest
@testable import HWYDCore

private let gather = ConversationApp(id: "com.gather.GatherV2", name: "Gather")
private let chrome = ConversationApp(id: "com.google.Chrome", name: "Google Chrome")
private let handy = ConversationApp(id: "com.pais.handy", name: "Handy")

private func microphone(_ app: ConversationApp) -> AppAudioActivity { AppAudioActivity(app: app, readsMicrophone: true, playsAudio: false) }
private func sound(_ app: ConversationApp) -> AppAudioActivity { AppAudioActivity(app: app, readsMicrophone: false, playsAudio: true) }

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
    private var watch = ConversationStartWatch(policy: ConversationStartPolicy(settle: 8, release: 60, listening: 600))

    func testMicrophoneHeldLongEnoughIsProposed() {
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 0))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 7.9))
        XCTAssertEqual(watch.observe([microphone(gather)], capturing: false, now: 8), gather)
    }

    func testShortDictationIsNotProposed() {
        XCTAssertNil(watch.observe([microphone(handy)], capturing: false, now: 0))
        XCTAssertNil(watch.observe([sound(handy)], capturing: false, now: 3))
        XCTAssertNil(watch.observe([sound(handy)], capturing: false, now: 20))
    }

    func testTwoShortDictationsDoNotAddUp() {
        _ = watch.observe([microphone(handy)], capturing: false, now: 0)
        _ = watch.observe([], capturing: false, now: 5)
        XCTAssertNil(watch.observe([microphone(handy)], capturing: false, now: 6))
        XCTAssertNil(watch.observe([microphone(handy)], capturing: false, now: 10), "Four seconds since the microphone opened again")
    }

    func testHelpersOfOneAppCountTogether() {
        _ = watch.observe([sound(chrome), microphone(chrome)], capturing: false, now: 0)
        XCTAssertEqual(watch.observe([sound(chrome), microphone(chrome)], capturing: false, now: 8), chrome)
    }

    func testProposalStandsWhileTheAppMutes() {
        _ = watch.observe([microphone(gather)], capturing: false, now: 0)
        _ = watch.observe([microphone(gather)], capturing: false, now: 8)
        XCTAssertEqual(watch.observe([sound(gather)], capturing: false, now: 30), gather)
    }

    func testAnsweredProposalDoesNotComeBackOnUnmute() {
        _ = watch.observe([microphone(gather)], capturing: false, now: 0)
        _ = watch.observe([microphone(gather)], capturing: false, now: 8)
        watch.dismiss()
        XCTAssertNil(watch.observe([sound(gather)], capturing: false, now: 20))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 40))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 100))
    }

    func testAppQuietForAMinuteIsProposedAgain() {
        _ = watch.observe([microphone(gather)], capturing: false, now: 0)
        _ = watch.observe([microphone(gather)], capturing: false, now: 8)
        watch.dismiss()
        XCTAssertNil(watch.observe([], capturing: false, now: 10))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 71), "Quiet for 61 seconds: a new conversation starts")
        XCTAssertEqual(watch.observe([microphone(gather)], capturing: false, now: 79), gather)
    }

    func testUnansweredProposalIsWithdrawnOnceTheAppIsQuiet() {
        _ = watch.observe([microphone(gather)], capturing: false, now: 0)
        _ = watch.observe([microphone(gather)], capturing: false, now: 8)
        XCTAssertEqual(watch.observe([], capturing: false, now: 10), gather)
        XCTAssertEqual(watch.observe([], capturing: false, now: 69), gather)
        XCTAssertNil(watch.observe([], capturing: false, now: 70))
        XCTAssertFalse(watch.isTracking)
    }

    func testSoundKeepsTheConversationAlive() {
        _ = watch.observe([microphone(gather)], capturing: false, now: 0)
        _ = watch.observe([microphone(gather)], capturing: false, now: 8)
        watch.dismiss()
        _ = watch.observe([sound(gather)], capturing: false, now: 10)
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 200))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 208), "The app never went quiet: same conversation")
    }

    func testAppThatKeepsPlayingLongAfterTheMicrophoneStartsANewConversation() {
        _ = watch.observe([microphone(chrome)], capturing: false, now: 0)
        _ = watch.observe([microphone(chrome)], capturing: false, now: 8)
        watch.dismiss()
        _ = watch.observe([sound(chrome)], capturing: false, now: 10)
        XCTAssertTrue(watch.observe([sound(chrome)], capturing: false, now: 609) == nil && watch.isTracking, "Muted for less than ten minutes: same conversation")
        XCTAssertNil(watch.observe([sound(chrome)], capturing: false, now: 610))
        XCTAssertFalse(watch.isTracking, "Ten minutes of playing without the microphone: the call is over")
        XCTAssertNil(watch.observe([microphone(chrome), sound(chrome)], capturing: false, now: 14_000))
        XCTAssertEqual(watch.observe([microphone(chrome), sound(chrome)], capturing: false, now: 14_008), chrome)
    }

    func testUnmutingRestartsTheListeningAllowance() {
        _ = watch.observe([microphone(gather)], capturing: false, now: 0)
        _ = watch.observe([microphone(gather)], capturing: false, now: 8)
        watch.dismiss()
        _ = watch.observe([sound(gather)], capturing: false, now: 10)
        _ = watch.observe([microphone(gather)], capturing: false, now: 500)
        _ = watch.observe([sound(gather)], capturing: false, now: 510)
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 1_000))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 1_008), "Never ten minutes in a row without the microphone")
    }

    func testNothingIsProposedDuringACapture() {
        XCTAssertNil(watch.observe([microphone(gather)], capturing: true, now: 0))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: true, now: 30))
    }

    func testConversationRecordedOnceIsNotProposedAfterTheCapture() {
        _ = watch.observe([microphone(gather)], capturing: true, now: 0)
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 30))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 60))
    }

    func testConversationRecordedWhileMutedIsNotProposedAfterTheCapture() {
        _ = watch.observe([microphone(gather)], capturing: false, now: 0)
        _ = watch.observe([sound(gather)], capturing: true, now: 3)
        _ = watch.observe([sound(gather)], capturing: true, now: 300)
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 310))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 320))
    }

    func testCaptureWithdrawsTheProposal() {
        _ = watch.observe([microphone(gather)], capturing: false, now: 0)
        _ = watch.observe([microphone(gather)], capturing: false, now: 8)
        XCTAssertNil(watch.observe([microphone(gather)], capturing: true, now: 9))
        XCTAssertNil(watch.observe([microphone(gather)], capturing: false, now: 20))
    }

    func testOneProposalAtATime() {
        _ = watch.observe([microphone(gather)], capturing: false, now: 0)
        _ = watch.observe([microphone(gather), microphone(chrome)], capturing: false, now: 8)
        XCTAssertEqual(watch.observe([microphone(gather), microphone(chrome)], capturing: false, now: 20), gather)
        watch.dismiss()
        XCTAssertEqual(watch.observe([microphone(gather), microphone(chrome)], capturing: false, now: 21), chrome)
    }

    func testTracksWhileAnAppIsInAConversation() {
        XCTAssertFalse(watch.isTracking)
        _ = watch.observe([microphone(handy)], capturing: false, now: 0)
        XCTAssertTrue(watch.isTracking)
        _ = watch.observe([], capturing: false, now: 3)
        XCTAssertTrue(watch.isTracking)
        _ = watch.observe([], capturing: false, now: 63)
        XCTAssertFalse(watch.isTracking)
    }
}

@MainActor
final class ConversationDetectorTests: XCTestCase {
    private var time: TimeInterval = 100
    private let activity = FixedAudioActivity()

    private func detector() -> ConversationDetector {
        ConversationDetector(activity: activity, policy: ConversationStartPolicy(settle: 8, release: 60, listening: 600), now: { [unowned self] in time })
    }

    func testProposesTheAppHoldingTheMicrophone() {
        let detector = detector()
        activity.report([microphone(gather)])
        XCTAssertNil(detector.proposal)
        XCTAssertEqual(activity.attention, .closely)
        time += 8
        activity.report([microphone(gather)])
        XCTAssertEqual(detector.proposal?.app, gather)
    }

    func testSameProposalIsNotPublishedAgain() {
        let detector = detector()
        var published: [ConversationProposal?] = []
        let changes = detector.$proposal.dropFirst().sink { published.append($0) }
        activity.report([microphone(gather)])
        time += 8
        activity.report([microphone(gather)])
        time += 2
        activity.report([microphone(gather)])
        XCTAssertEqual(published.count, 1)
        changes.cancel()
    }

    func testAnsweringWithdrawsTheProposal() {
        let detector = detector()
        activity.report([microphone(gather)])
        time += 8
        activity.report([microphone(gather)])
        detector.answer()
        XCTAssertNil(detector.proposal)
        time += 2
        activity.report([microphone(gather)])
        XCTAssertNil(detector.proposal)
    }

    func testCaptureWithdrawsTheProposalAtOnce() {
        let detector = detector()
        activity.report([microphone(gather)])
        time += 8
        activity.report([microphone(gather)])
        detector.isCapturing = true
        XCTAssertNil(detector.proposal)
    }

    func testTurnedOffProposesNothingAndStopsWatching() {
        let detector = detector()
        activity.report([microphone(gather)])
        time += 8
        activity.report([microphone(gather)])
        detector.isEnabled = false
        XCTAssertNil(detector.proposal)
        XCTAssertEqual(activity.attention, .off)
        time += 10
        activity.report([microphone(gather)])
        XCTAssertNil(detector.proposal)
    }

    func testStartedOffLooksAtNothing() {
        let detector = ConversationDetector(activity: activity, enabled: false, now: { [unowned self] in time })
        XCTAssertEqual(activity.attention, .off)
        activity.report([microphone(gather)])
        time += 8
        activity.report([microphone(gather)])
        XCTAssertNil(detector.proposal)
    }

    func testTurnedOnAgainStartsFromScratch() {
        let detector = detector()
        detector.isEnabled = false
        activity.report([microphone(gather)])
        time += 30
        detector.isEnabled = true
        activity.report([microphone(gather)])
        XCTAssertNil(detector.proposal, "The eight seconds count from the moment detection is on")
        time += 8
        activity.report([microphone(gather)])
        XCTAssertEqual(detector.proposal?.app, gather)
    }

    func testPublishesWhatTheLookedAtAppsDo() {
        let detector = detector()
        detector.ignored = [handy.id]
        activity.report([microphone(handy), sound(gather)])
        XCTAssertEqual(detector.looked, [sound(gather)])
        detector.isEnabled = false
        XCTAssertEqual(detector.looked, [])
    }

    func testIgnoredAppIsNeverProposed() {
        let detector = detector()
        detector.ignored = [handy.id]
        activity.report([microphone(handy)])
        XCTAssertEqual(activity.attention, .changes, "Nothing to follow")
        time += 8
        activity.report([microphone(handy), microphone(gather)])
        XCTAssertNil(detector.proposal)
        time += 8
        activity.report([microphone(handy), microphone(gather)])
        XCTAssertEqual(detector.proposal?.app, gather)
    }

    func testIgnoringTheProposedAppWithdrawsTheProposal() {
        let detector = detector()
        activity.report([microphone(gather)])
        time += 8
        activity.report([microphone(gather)])
        detector.ignored = [gather.id]
        XCTAssertNil(detector.proposal)
        XCTAssertEqual(activity.attention, .changes)
    }

    func testAppNoLongerIgnoredIsProposedOnceItHeldTheMicrophone() {
        let detector = detector()
        detector.ignored = [gather.id]
        activity.report([microphone(gather)])
        time += 30
        detector.ignored = []
        XCTAssertNil(detector.proposal, "The eight seconds count from the moment the app is looked at")
        time += 8
        activity.report([microphone(gather)])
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
        activity.report([])
        XCTAssertEqual(activity.attention, .changes)
    }

    func testStopsWatchingCloselyOnceTheCallIsOverAndTheAppStillPlays() {
        let detector = detector()
        activity.report([microphone(chrome)])
        time += 8
        activity.report([microphone(chrome)])
        detector.answer()
        activity.report([sound(chrome)])
        XCTAssertEqual(activity.attention, .closely)
        time += 600
        activity.report([sound(chrome)])
        XCTAssertEqual(activity.attention, .occasionally)
    }

    func testStopsWatchingCloselyOnceEveryAppIsQuiet() {
        let detector = detector()
        activity.report([microphone(handy)])
        XCTAssertEqual(activity.attention, .closely)
        time += 3
        activity.report([])
        time += 60
        activity.report([])
        XCTAssertEqual(activity.attention, .changes)
        XCTAssertNil(detector.proposal)
    }
}
