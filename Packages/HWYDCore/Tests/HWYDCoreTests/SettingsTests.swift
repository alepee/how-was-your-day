import XCTest
@testable import HWYDCore

/// Typed preferences: defaults, stored formats of earlier versions, and the two adapters.
final class SettingsTests: XCTestCase {
    func testMissingOrInvalidValuesFallBackToTheKeyDefault() {
        let store = InMemorySettings(["newSession.kind": "unknown-kind", "calendar.lead": "soon"])
        XCTAssertEqual(store.value(.newSessionKind), .exchange)
        XCTAssertEqual(store.value(.calendarLeadMinutes), 5)
        XCTAssertEqual(store.value(.summaryAgentCommand), ACPAgentPreset.claudeCode.command)
        XCTAssertNil(store.value(.appearance))
        XCTAssertFalse(store.value(.diarizationEnabled))
        XCTAssertTrue(store.contains(.newSessionKind))
        XCTAssertFalse(store.contains(.diarizationEnabled))
    }

    func testRecordingOverlayIsHiddenUntilTheUserPicksALayout() {
        let store = InMemorySettings(["capture.overlay": "diagonal"])
        XCTAssertEqual(store.value(.recordingOverlay), .hidden)
        store.set(.vertical, for: .recordingOverlay)
        XCTAssertEqual(store.storedValue(forKey: "capture.overlay") as? String, "vertical")
        XCTAssertEqual(store.value(.recordingOverlay), .vertical)
    }

    func testValuesRoundTripAndRemove() {
        let store = InMemorySettings()
        store.set("codex-acp", for: .summaryAgentCommand)
        store.set("~/Notes", for: .calendarExclusions)
        store.set(["a", "b"], for: .calendarSelection)
        store.set(Data(), for: .recordingShortcut)
        XCTAssertEqual(store.value(.summaryAgentCommand), "codex-acp")
        XCTAssertEqual(store.value(.calendarExclusions), "~/Notes")
        XCTAssertNil(store.value(.appearance))
        XCTAssertEqual(store.value(.calendarSelection), ["a", "b"])
        XCTAssertEqual(store.value(.recordingShortcut), Data())
        store.set(nil, for: .calendarExclusions)
        XCTAssertFalse(store.contains(.calendarExclusions))
        store.remove(.calendarSelection)
        XCTAssertEqual(store.value(.calendarSelection), [])
    }

    /// The UserDefaults adapter reads what `UserDefaults.set` wrote in earlier versions, under the same names.
    func testUserDefaultsAdapterKeepsTheExistingKeysAndFormats() throws {
        let suite = "HWYDSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "diarizationEnabled")
        defaults.set(10, forKey: "calendar.lead")
        defaults.set("codex-acp", forKey: "summary.agent.command")
        defaults.set("voice-memo", forKey: "newSession.kind")
        defaults.set("dark", forKey: "appearancePreference")
        defaults.set("YES", forKey: "calendar.enabled")
        let store = UserDefaultsSettings(defaults)
        XCTAssertTrue(store.value(.diarizationEnabled))
        XCTAssertEqual(store.value(.calendarLeadMinutes), 10)
        XCTAssertEqual(store.value(.summaryAgentCommand), "codex-acp")
        XCTAssertEqual(store.value(.newSessionKind), .voiceMemo)
        XCTAssertEqual(store.value(.appearance), "dark")
        XCTAssertTrue(store.value(.calendarEnabled))
        store.set(false, for: .diarizationEnabled)
        store.set(.meeting, for: .newSessionKind)
        XCTAssertEqual(defaults.object(forKey: "diarizationEnabled") as? Bool, false)
        XCTAssertEqual(defaults.string(forKey: "newSession.kind"), "meeting")
        store.remove(.appearance)
        XCTAssertNil(defaults.object(forKey: "appearancePreference"))
    }
}
