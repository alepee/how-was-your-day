import XCTest
@testable import HWYDCore

/// Claude on a Mac with Claude Desktop but without the `claude` command: finding Desktop's Claude
/// Code, installing HWYD's copy of the adapter, and signing in.
final class ClaudeDesktopCodeTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hwyd-home-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    /// Lays out a Claude Code the way Claude Desktop does.
    @discardableResult
    private func desktopCode(_ version: String, build: String = "0a42002829ef", verified: Bool = true) throws -> URL {
        let base = ClaudeDesktopCode.root(home: home.path).appendingPathComponent(version).appendingPathComponent(build)
        let executable = base.appendingPathComponent("claude.app/Contents/MacOS/claude")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try script("#!/bin/sh\necho desktop\n", at: executable)
        if verified { try Data().write(to: base.appendingPathComponent(".verified")) }
        return executable
    }
    private func script(_ text: String, at url: URL) throws {
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func testTheNewestVerifiedClaudeCodeRecentEnoughIsChosen() throws {
        XCTAssertNil(ClaudeDesktopCode.executable(home: home.path), "No Claude Desktop, no Claude Code")
        try desktopCode("2.1.300")
        XCTAssertNil(ClaudeDesktopCode.executable(home: home.path), "Too old for the adapter")
        let current = try desktopCode("2.1.334")
        try desktopCode("2.1.340", verified: false)
        try FileManager.default.createDirectory(at: ClaudeDesktopCode.root(home: home.path).appendingPathComponent("latest"), withIntermediateDirectories: true)
        XCTAssertEqual(ClaudeDesktopCode.executable(home: home.path), current, "An unfinished download and other names are skipped")
        let newer = try desktopCode("2.10.0")
        XCTAssertEqual(ClaudeDesktopCode.executable(home: home.path), newer, "Versions compare by number, not as text")
    }

    func testVersionsAreReadOnlyFromThreeNumbers() {
        XCTAssertEqual(ClaudeDesktopCode.version("2.1.334"), [2, 1, 334])
        XCTAssertNil(ClaudeDesktopCode.version("2.1"))
        XCTAssertNil(ClaudeDesktopCode.version("2.1.x"))
        XCTAssertNil(ClaudeDesktopCode.version(".staging-1"))
    }

    /// Agent processes find HWYD's adapter on their search path, and are told where Desktop's Claude Code is.
    func testAgentEnvironmentNamesDesktopsClaudeCode() throws {
        var environment = AgentSearchPath.environment(shellPath: "/usr/bin", home: home.path)
        XCTAssertNil(environment[ClaudeAgentAdapter.claudeCodeVariable])
        XCTAssertTrue(environment["PATH"]!.split(separator: ":").contains(Substring(ClaudeAgentAdapter.binDirectory(home: home.path).path)))
        let executable = try desktopCode("2.1.334")
        environment = AgentSearchPath.environment(shellPath: "/usr/bin", home: home.path)
        XCTAssertEqual(environment[ClaudeAgentAdapter.claudeCodeVariable], executable.path)
    }

    func testDesktopAloneOffersOnlyClaudeDesktop() throws {
        try desktopCode("2.1.334")
        var environment = AgentSearchPath.environment(shellPath: nil, home: home.path)
        // Keep the real user's Claude and adapter out of this installation.
        environment["PATH"] = "/usr/bin:/bin"
        let output = try runShell(ClaudeAgentAdapter.detectionScript, environment).0
        let inventory = ACPAgentPreset.inventory(fromDetectionOutput: output)
        XCTAssertEqual(inventory.ready, [])
        XCTAssertEqual(inventory.installable, [ACPAgentPreset.claudeDesktop.command])
        XCTAssertEqual(inventory.preferredClaudeCommand, ACPAgentPreset.claudeDesktop.command)
    }

    func testThePinnedArchiveMatchesThisMac() {
        XCTAssertEqual(ClaudeAgentAdapter.archive(architecture: "arm64")?.url.absoluteString,
                       "https://github.com/agentclientprotocol/claude-agent-acp/releases/download/v0.114.0/claude-agent-acp-darwin-arm64.zip")
        XCTAssertNotNil(ClaudeAgentAdapter.archive(architecture: "x64"))
        XCTAssertNil(ClaudeAgentAdapter.archive(architecture: "ppc"))
        XCTAssertTrue(ClaudeAgentAdapter.archive.url.lastPathComponent.hasPrefix("claude-agent-acp-darwin-"))
    }

    /// Builds a release-like archive whose adapter prints the Claude Code it was told to run.
    private func archive() throws -> (file: URL, sha256: String) {
        let content = home.appendingPathComponent("release", isDirectory: true)
        try FileManager.default.createDirectory(at: content, withIntermediateDirectories: true)
        try script("#!/bin/sh\necho \"adapter cli=$CLAUDE_CODE_EXECUTABLE args=$*\"\n", at: content.appendingPathComponent("claude-agent-acp"))
        try script("#!/bin/sh\necho bundled\n", at: content.appendingPathComponent("claude"))
        let file = home.appendingPathComponent("release.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", content.path, file.path]
        try zip.run(); zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        return (file, try ClaudeAgentAdapter.sha256(of: file))
    }
    private func run(_ executable: URL, environment: [String: String]) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = executable
        process.arguments = ["--flag"]
        process.environment = environment
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testInstalledAdapterRunsTheClaudeCodeHWYDNames() throws {
        let (file, sha256) = try archive()
        let stale = ClaudeAgentAdapter.directory(home: home.path).appendingPathComponent("0.100.0")
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try ClaudeAgentAdapter.install(archive: file, expectedSHA256: sha256, home: home.path)

        let root = ClaudeAgentAdapter.directory(home: home.path)
        let wrapper = ClaudeAgentAdapter.binDirectory(home: home.path).appendingPathComponent("claude-agent-acp")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: wrapper.path))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: root.appendingPathComponent("\(ClaudeAgentAdapter.version)/claude-agent-acp").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("\(ClaudeAgentAdapter.version)/claude").path),
                       "The archive's own Claude CLI is not kept")
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path), "An earlier version is removed")

        XCTAssertEqual(try run(wrapper, environment: ["PATH": "/usr/bin:/bin", ClaudeAgentAdapter.claudeCodeVariable: "/desktop/claude"]),
                       "adapter cli=/desktop/claude args=--flag")
        let bin = home.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try script("#!/bin/sh\necho '2.1.334 (Claude Code)'\n", at: bin.appendingPathComponent("claude"))
        XCTAssertEqual(try run(wrapper, environment: ["PATH": bin.path + ":/usr/bin:/bin", ClaudeAgentAdapter.claudeCodeVariable: "/desktop/claude"]),
                       "adapter cli=\(bin.path)/claude args=--flag", "The user's own claude command comes first")
        XCTAssertEqual(try run(wrapper, environment: ["PATH": "/usr/bin:/bin"]), "",
                       "Without any Claude Code, the wrapper stops with a message instead of starting the adapter")

        let desktop = try desktopCode("2.1.334")
        let cli = bin.appendingPathComponent("claude")
        var environment = AgentSearchPath.environment(shellPath: bin.path, home: home.path)
        environment["PATH"] = "\(bin.path):\(ClaudeAgentAdapter.binDirectory(home: home.path).path):/usr/bin:/bin"
        let alias = bin.appendingPathComponent("claude-agent-acp")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: wrapper)
        let probe = ClaudeAgentAdapter.detectionScript + "\n" + ClaudeAgentAdapter.legacyAdapterDetectionScript
        let inventory = ACPAgentPreset.inventory(fromDetectionOutput: try runShell(probe, environment).0)
        XCTAssertEqual(inventory.ready, [ACPAgentPreset.claudeCode.command, ACPAgentPreset.claudeDesktop.command, ACPAgentPreset.claude.command])
        XCTAssertNil(inventory.preferredClaudeCommand, "Both sources are installed, so keep the legacy choice")
        XCTAssertEqual(try runShell(ClaudeAgentAdapter.launchScript(for: .desktop), environment).0, "adapter cli=\(desktop.path) args=",
                       "Even when a link to the legacy wrapper comes first")
        XCTAssertEqual(try runShell(ClaudeAgentAdapter.launchScript(for: .code), environment).0, "adapter cli=\(cli.path) args=")
        try FileManager.default.removeItem(at: desktop)
        environment = AgentSearchPath.environment(shellPath: bin.path, home: home.path)
        XCTAssertEqual(try runShell(ClaudeAgentAdapter.launchScript(for: .desktop), environment).1, 127,
                       "A Desktop selection cannot fall back to the standalone command")

        try FileManager.default.removeItem(at: alias)
        try script("#!/bin/sh\necho external\n", at: alias)
        let withExternal = ACPAgentPreset.inventory(fromDetectionOutput: try runShell(probe, environment).0)
        XCTAssertEqual(withExternal.ready, [ACPAgentPreset.claudeCode.command, ACPAgentPreset.claude.command])
        XCTAssertNil(withExternal.preferredClaudeCommand, "An external adapter was free to use its own CLI")
    }

    func testAnArchiveThatIsNotThePinnedOneIsRefused() throws {
        let (file, _) = try archive()
        XCTAssertThrowsError(try ClaudeAgentAdapter.install(archive: file, expectedSHA256: String(repeating: "0", count: 64), home: home.path)) {
            XCTAssertEqual($0 as? ClaudeAgentAdapter.InstallFailure, .checksumMismatch)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: ClaudeAgentAdapter.binDirectory(home: home.path).path))
    }

    func testWrapperQuotesTheAdapterPath() {
        let script = ClaudeAgentAdapter.wrapperScript(adapter: URL(fileURLWithPath: "/Users/o'neil/Library/Application Support/HWYD/Agents/0.114.0/claude-agent-acp"))
        XCTAssertTrue(script.contains(#"exec '/Users/o'\''neil/Library/Application Support/HWYD/Agents/0.114.0/claude-agent-acp' "$@""#))
    }

    func testSignInStateIsReadFromAuthStatus() {
        XCTAssertEqual(ClaudeSignIn.isSignedIn(statusOutput: #"{"loggedIn": false, "authMethod": "none"}"#), false)
        XCTAssertEqual(ClaudeSignIn.isSignedIn(statusOutput: "warning\n{\"loggedIn\": true}\n"), true)
        XCTAssertNil(ClaudeSignIn.isSignedIn(statusOutput: "command not found"))
    }

    /// The sign-in scripts run the Claude Code HWYD names, else the `claude` command, and say when there is none.
    func testSignInScriptsRunTheNamedClaudeCode() throws {
        let cli = home.appendingPathComponent("claude")
        try script("#!/bin/sh\nif [ \"$1\" = --version ]; then echo '2.1.340 (Claude Code)'; else echo \"cli $*\"; fi\n", at: cli)
        XCTAssertEqual(try runShell(ClaudeSignIn.statusScript, ["PATH": "/usr/bin:/bin", ClaudeAgentAdapter.claudeCodeVariable: cli.path]).0, "cli auth status")
        XCTAssertEqual(try runShell(ClaudeSignIn.statusScript, ["PATH": home.path + ":/usr/bin:/bin", ClaudeAgentAdapter.claudeCodeVariable: "/nowhere/claude"]).0,
                       "cli auth status", "The user's own claude command comes first")
        XCTAssertEqual(try runShell(ClaudeSignIn.signInScript, ["PATH": home.path + ":/usr/bin:/bin"]).0, "cli auth login --claudeai")
        XCTAssertEqual(try runShell(ClaudeSignIn.statusScript, ["PATH": "/usr/bin:/bin"]).1, ClaudeSignIn.missingStatus)

        // A `claude` too old for the adapter gives way to Desktop's Claude Code, and is kept only without it.
        let old = home.appendingPathComponent("old", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try script("#!/bin/sh\nif [ \"$1\" = --version ]; then echo '2.1.300 (Claude Code)'; else echo \"old $*\"; fi\n", at: old.appendingPathComponent("claude"))
        XCTAssertEqual(try runShell(ClaudeSignIn.statusScript, ["PATH": old.path + ":/usr/bin:/bin", ClaudeAgentAdapter.claudeCodeVariable: cli.path]).0, "cli auth status")
        XCTAssertEqual(try runShell(ClaudeSignIn.statusScript, ["PATH": old.path + ":/usr/bin:/bin"]).0, "old auth status")
        try script("#!/bin/sh\nif [ \"$1\" = --version ]; then echo '2.10.0 (Claude Code)'; else echo \"new $*\"; fi\n", at: old.appendingPathComponent("claude"))
        let both = ["PATH": old.path + ":/usr/bin:/bin", ClaudeAgentAdapter.claudeCodeVariable: cli.path]
        XCTAssertEqual(try runShell(ClaudeSignIn.statusScript, both).0, "new auth status",
                       "Versions compare by number")
        XCTAssertEqual(try runShell(ClaudeSignIn.statusScript(for: .claudeDesktop), both).0, "cli auth status")
        XCTAssertEqual(try runShell(ClaudeSignIn.signInScript(for: .claudeCode), both).0, "new auth login --claudeai")
        try script("#!/bin/sh\n[ \"$1\" = --version ] && exit 1; echo \"silent $*\"\n", at: old.appendingPathComponent("claude"))
        XCTAssertEqual(try runShell(ClaudeSignIn.statusScript, both).0, "cli auth status",
                       "A claude that does not tell its version is not taken for a recent one")
    }

    private func runShell(_ script: String, _ environment: [String: String]) throws -> (String, Int32) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = environment
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (output.trimmingCharacters(in: .whitespacesAndNewlines), process.terminationStatus)
    }
}

/// A discovery whose Claude must be signed in, and records the sign-in.
private actor SignInDiscovery: AgentDiscovery {
    enum Outcome { case succeeds, fails, waitsForTheUser }
    private(set) var signIns = 0
    private var signedIn = false
    let outcome: Outcome
    init(_ outcome: Outcome) { self.outcome = outcome }
    func inventory() async -> AgentInventory { AgentInventory(ready: [ACPAgentPreset.claudeCode.command]) }
    func installAdapter(for preset: ACPAgentPreset) async throws {}
    func needsSignIn(for preset: ACPAgentPreset) async -> Bool { !signedIn }
    func signIn(for preset: ACPAgentPreset) async throws {
        signIns += 1
        switch outcome {
        case .succeeds: signedIn = true
        case .fails: throw CocoaError(.userCancelled)
        // The user never answers in the browser: only cancelling ends it.
        case .waitsForTheUser: try await Task.sleep(for: .seconds(24 * 3600))
        }
    }
}

/// An adapter whose installation ends without the agent being found.
private struct VanishingAdapterDiscovery: AgentDiscovery {
    func inventory() async -> AgentInventory { AgentInventory(installable: [ACPAgentPreset.claudeCode.command]) }
    func installAdapter(for preset: ACPAgentPreset) async throws {}
    func needsSignIn(for preset: ACPAgentPreset) async -> Bool { false }
    func signIn(for preset: ACPAgentPreset) async throws {}
}

@MainActor
final class AgentSignInTests: XCTestCase {
    func testExamplesAndCustomCommandsAreNotChecked() {
        let examples = SummarySettings(store: InMemorySettings(["summary.enabled": true]), usesSystem: false, notifier: RecordingNotifier(),
                                       discovery: FixedAgentDiscovery([ACPAgentPreset.claudeCode.command]))
        examples.isDemo = true
        examples.checkAgent()
        XCTAssertEqual(examples.agentReadiness, .unknown)
        let custom = SummarySettings(store: InMemorySettings(["summary.enabled": true, "summary.agent.command": "my-agent --acp"]),
                                     usesSystem: false, notifier: RecordingNotifier(), discovery: FixedAgentDiscovery([ACPAgentPreset.claudeCode.command]))
        custom.checkAgent()
        XCTAssertEqual(custom.agentReadiness, .unknown)
    }

    func testChoosingAnotherAgentForgetsWhatWasShownForThePreviousOne() async throws {
        let settings = SummarySettings(store: InMemorySettings(["summary.enabled": true]), usesSystem: false, notifier: RecordingNotifier(),
                                       discovery: FixedAgentDiscovery([ACPAgentPreset.claudeCode.command]))
        settings.checkAgent()
        for _ in 0..<1000 where settings.agentReadiness == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.agentReadiness, .ready)
        settings.agentCommand = "codex-acp"
        settings.checkAgent()
        XCTAssertEqual(settings.agentReadiness, .unknown, "Nothing about Codex is known until its own check ends")
        for _ in 0..<1000 where settings.agentReadiness == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.agentReadiness, .unavailable)
    }

    func testAnAdapterStillMissingAfterItsInstallationIsToldInsteadOfLooping() async throws {
        let notifier = RecordingNotifier()
        let settings = SummarySettings(store: InMemorySettings(["summary.enabled": true]), usesSystem: false, notifier: notifier,
                                       discovery: VanishingAdapterDiscovery())
        settings.checkAgent()
        for _ in 0..<1000 where settings.agentReadiness == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        settings.setUpChosenAgent()
        for _ in 0..<1000 where notifier.notices.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(notifier.notices.count, 1)
    }

    func testConnectingSignsClaudeInFirst() async throws {
        let discovery = SignInDiscovery(.succeeds)
        let settings = SummarySettings(store: InMemorySettings(), usesSystem: true, notifier: RecordingNotifier(), discovery: discovery)
        settings.connectAgent(ACPAgentPreset.claudeCode.command)
        // The bound only limits a failure; success is the agent being connected.
        for _ in 0..<1000 where !settings.enabled { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.agentCommand, ACPAgentPreset.claudeCode.command)
        let signIns = await discovery.signIns
        XCTAssertEqual(signIns, 1)
        XCTAssertNil(settings.signingInAgent)
    }

    func testAnUnfinishedSignInLeavesTheSettingsUnchangedAndSaysSo() async throws {
        let notifier = RecordingNotifier()
        let settings = SummarySettings(store: InMemorySettings(), usesSystem: true, notifier: notifier, discovery: SignInDiscovery(.fails))
        settings.connectAgent(ACPAgentPreset.claudeCode.command)
        for _ in 0..<1000 where notifier.notices.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(notifier.notices.count, 1)
        XCTAssertFalse(settings.enabled)
        for _ in 0..<1000 where settings.installingAgent != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(settings.installingAgent)
    }

    func testTheSettingsOfferSignInOnlyWhenTheChosenAgentNeedsIt() async throws {
        let store = InMemorySettings(["summary.enabled": true, "summary.agent.command": ACPAgentPreset.claudeCode.command])
        let settings = SummarySettings(store: store, usesSystem: false, notifier: RecordingNotifier(), discovery: SignInDiscovery(.succeeds))
        settings.checkAgent()
        for _ in 0..<1000 where settings.agentReadiness == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.agentReadiness, .needsSignIn)
        settings.setUpChosenAgent()
        for _ in 0..<1000 where settings.agentReadiness != .ready { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.agentReadiness, .ready)
        XCTAssertFalse(settings.automatic, "Setting the agent up changes no other setting")
    }

    func testTheAgentIsNotCheckedWhileSummariesAreOff() async throws {
        let settings = SummarySettings(store: InMemorySettings(), usesSystem: false, notifier: RecordingNotifier(), discovery: SignInDiscovery(.succeeds))
        settings.checkAgent()
        XCTAssertEqual(settings.agentReadiness, .unknown)
    }

    /// The default agent after the welcome tour may not be on this Mac: turning summaries on says
    /// what is missing, and installs it in one click when HWYD can.
    func testTurningSummariesOnTellsWhatTheChosenAgentLacks() async throws {
        let store = InMemorySettings(["summary.enabled": true])
        let missing = SummarySettings(store: store, usesSystem: false, notifier: RecordingNotifier(), discovery: FixedAgentDiscovery(["codex-acp"]))
        missing.checkAgent()
        for _ in 0..<1000 where missing.agentReadiness == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(missing.agentReadiness, .unavailable)
        XCTAssertEqual(missing.detectedAgents, ["codex-acp"], "The agents found are known, to offer another one")

        let installable = SummarySettings(store: store, usesSystem: false, notifier: RecordingNotifier(),
                                          discovery: FixedAgentDiscovery([], installable: [ACPAgentPreset.claudeCode.command]))
        installable.checkAgent()
        for _ in 0..<1000 where installable.agentReadiness == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(installable.agentReadiness, .installable)
        installable.setUpChosenAgent()
        for _ in 0..<1000 where installable.agentReadiness != .ready { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(installable.agentReadiness, .ready)
    }

    func testASignInGivenUpInTheBrowserCanBeCancelledSilently() async throws {
        let notifier = RecordingNotifier()
        let settings = SummarySettings(store: InMemorySettings(), usesSystem: true, notifier: notifier, discovery: SignInDiscovery(.waitsForTheUser))
        settings.connectAgent(ACPAgentPreset.claudeCode.command)
        for _ in 0..<1000 where settings.signingInAgent == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.signingInAgent, ACPAgentPreset.claudeCode.command)
        settings.cancelAgentSetup()
        for _ in 0..<1000 where settings.installingAgent != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(settings.installingAgent)
        XCTAssertNil(settings.signingInAgent)
        XCTAssertFalse(settings.enabled)
        XCTAssertTrue(notifier.notices.isEmpty, "Cancelling is the user's choice: nothing to report")
    }

    func testAMissingClaudeCodeIsToldInTheUsersLanguage() {
        XCTAssertTrue(ClaudeAgentAdapter.wrapperScript(adapter: URL(fileURLWithPath: "/a")).contains(ClaudeAgentAdapter.missingClaudeCodeMarker))
        XCTAssertFalse(AgentSummaryFailure.claudeCodeMissing.errorDescription!.contains(ClaudeAgentAdapter.missingClaudeCodeMarker))
    }

    func testClaudeAskingToSignInPointsToTheSettings() {
        XCTAssertNotEqual(AgentSummaryFailure.claudeSignInRequired("x").errorDescription, AgentSummaryFailure.authenticationRequired("").errorDescription)
    }
}
