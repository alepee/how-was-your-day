import XCTest
@testable import HWYDCore

final class AppUpdatesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testADismissedUpdateStaysQuietForADay() {
        XCTAssertTrue(UpdateReminder.mayShow(version: "42", dismissedVersion: nil, dismissedAt: nil, now: now))
        XCTAssertFalse(UpdateReminder.mayShow(version: "42", dismissedVersion: "42", dismissedAt: now.addingTimeInterval(-3600), now: now))
        XCTAssertFalse(UpdateReminder.mayShow(version: "42", dismissedVersion: "42", dismissedAt: now.addingTimeInterval(-86_399), now: now))
        XCTAssertTrue(UpdateReminder.mayShow(version: "42", dismissedVersion: "42", dismissedAt: now.addingTimeInterval(-86_400), now: now))
    }

    func testADismissalDatedInTheFutureHoldsNothingBack() {
        XCTAssertTrue(UpdateReminder.mayShow(version: "42", dismissedVersion: "42", dismissedAt: now.addingTimeInterval(3600), now: now))
    }

    func testANewerReleaseIsShownDespiteADismissal() {
        XCTAssertTrue(UpdateReminder.mayShow(version: "43", dismissedVersion: "42", dismissedAt: now, now: now))
    }

    private let notes = """
    v1.4.0: trim recordings
    Trim.

    v1.3.1: fix Codex
    Fix.

    v1.3.0: choose your model
    Model.

    v1.0.0: agents
    Agents.
    """

    func testKeepsOnlyReleasesNewerThanTheInstalledOne() {
        let length = ReleaseNotesHistory.unseenLength(in: notes, installedVersion: "1.3.0")
        XCTAssertEqual(length.map { String((notes as NSString).substring(to: $0)) }, "v1.4.0: trim recordings\nTrim.\n\nv1.3.1: fix Codex\nFix.")
    }

    func testAVersionMissingFromTheNotesCutsAtTheNextOlderRelease() {
        let length = ReleaseNotesHistory.unseenLength(in: notes, installedVersion: "1.2.0")
        XCTAssertEqual(length, (notes as NSString).range(of: "Model.").upperBound)
    }

    func testShowsEverythingWhenNothingOlderIsListedOrTheVersionIsUnknown() {
        XCTAssertNil(ReleaseNotesHistory.unseenLength(in: notes, installedVersion: "0.19.0"))
        XCTAssertNil(ReleaseNotesHistory.unseenLength(in: notes, installedVersion: "abc-dev"))
        XCTAssertNil(ReleaseNotesHistory.unseenLength(in: notes, installedVersion: "1.4.0"), "nothing newer: keep the text Sparkle chose")
    }

    func testReadsMarkdownHeadingsAndComparesNumerically() {
        let markdown = "# v1.10.0: ten\nTen.\n# v1.9.0: nine\nNine.\n"
        XCTAssertEqual(ReleaseNotesHistory.unseenLength(in: markdown, installedVersion: "1.9.0"), (markdown as NSString).range(of: "Ten.").upperBound)
    }

    func testCountsUTF16OffsetsPastEmojiAndReadsThemelessHeadings() {
        let text = "v1.5.0: new\n🎯 Highlights ⚠️\nv1.4.0\nOld.\n"
        let length = ReleaseNotesHistory.unseenLength(in: text, installedVersion: "1.4.0")
        XCTAssertEqual(length.map { (text as NSString).substring(to: $0) }, "v1.5.0: new\n🎯 Highlights ⚠️")
    }

    func testSkipsLinesTheCallerDoesNotTreatAsHeadings() {
        let text = "v1.5.0: new\nv1.4.0: regression fixed in this release\nMore.\nv1.4.0: old\nOld.\n"
        let paragraph = (text as NSString).range(of: "v1.4.0: regression").location
        let length = ReleaseNotesHistory.unseenLength(in: text, installedVersion: "1.4.0") { $0.location != paragraph }
        XCTAssertEqual(length, (text as NSString).range(of: "More.").upperBound)
    }

    func testWithoutIntentsOnlyAMarkdownHeadingCutsTheNotes() {
        let text = "# v1.6.0: new\nv1.3.0: behavior restored for imports.\n# v1.5.0: older\nOlder.\n# v1.4.0: installed\nOld.\n"
        let length = ReleaseNotesHistory.unseenLength(in: text, installedVersion: "1.4.0") { ReleaseNotesHistory.isMarkdownHeading(in: text, at: $0) }
        XCTAssertEqual(length, (text as NSString).range(of: "Older.").upperBound)
    }
}
