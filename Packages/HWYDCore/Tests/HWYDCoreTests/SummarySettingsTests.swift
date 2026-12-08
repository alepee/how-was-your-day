import XCTest
@testable import HWYDCore

/// Summary settings over an in-memory store. `usesSystem: false` keeps the stored preferences untouched.
@MainActor final class SummarySettingsTests: XCTestCase {
    func testLoadsStoredValuesAndDefaults() {
        let store = InMemorySettings(["summary.enabled": true, "summary.agent.command": "codex-acp"])
        let settings = SummarySettings(store: store, usesSystem: false, notifier: RecordingNotifier())
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(settings.agentDirectory, "~")
        XCTAssertEqual(settings.configuration, SummaryConfiguration(enabled: true, agentCommand: "codex-acp"))
    }

    func testUsingAnAgentTurnsSummariesOnWithIt() {
        let store = InMemorySettings()
        let settings = SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier())
        settings.useAgent("codex-acp")
        XCTAssertEqual(settings.configuration, SummaryConfiguration(enabled: true, agentCommand: "codex-acp"))
        XCTAssertEqual(store.value(.summaryAgentCommand), "codex-acp")
        XCTAssertTrue(store.value(.summaryEnabled))
        XCTAssertTrue(store.value(.summaryAutomatic))
        XCTAssertNotNil(store.value(.summaryAutomaticSince))
    }

    func testSavesOnlyForTheInstalledAppOutsideDemo() {
        let store = InMemorySettings()
        let preview = SummarySettings(store: store, usesSystem: false, notifier: RecordingNotifier())
        preview.enabled = true; preview.save()
        XCTAssertFalse(store.contains(.summaryEnabled))

        let settings = SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier())
        settings.isDemo = true
        settings.enabled = true; settings.save()
        XCTAssertFalse(store.contains(.summaryEnabled))
        settings.isDemo = false
        settings.agentDirectory = "~/Notes"; settings.save()
        XCTAssertTrue(store.value(.summaryEnabled))
        XCTAssertEqual(store.value(.summaryAgentDirectory), "~/Notes")
    }

    // MARK: Upgrade from the removed local and hosted providers

    private func keyItem(_ provider: String) -> SecretItem { SecretItem(service: "dev.lepee.hwyd.summary-api-key", account: provider) }

    func testAHostedProviderTurnsTheSummaryOffAndItsKeysAreDeleted() {
        let store = InMemorySettings(["summary.enabled": true, "summary.automatic": true, "summary.automatic.since": Date(),
                                      "summary.service": "anthropic", "summary.model.anthropic": "claude-test", "summary.model.openai": "gpt-test",
                                      "summary.endpoint": "http://127.0.0.1:1234/v1", "summary.contextTokens": 65536])
        let voicePrint = SecretItem(service: "dev.lepee.hwyd.voice", account: "someone")
        let vault = InMemorySecretVault([keyItem("anthropic"): Data("sk-1".utf8), keyItem("openai"): Data("sk-2".utf8), voicePrint: Data([1])])
        let settings = SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier(), secrets: vault)
        XCTAssertFalse(settings.enabled, "No transcript goes to an agent the user did not choose")
        XCTAssertFalse(settings.automatic)
        XCTAssertEqual(settings.configuration, SummaryConfiguration(enabled: false))
        XCTAssertEqual(vault.stored, [voicePrint], "Only the summary API keys are deleted")
        for name in ["summary.service", "summary.model.anthropic", "summary.model.openai", "summary.endpoint", "summary.contextTokens"] {
            XCTAssertNil(store.storedValue(forKey: name), name)
        }
        XCTAssertNil(store.value(.summaryAutomaticSince))
        // Choosing an agent turns the summary back on, and the migration does not run again.
        settings.useAgent("claude-agent-acp")
        XCTAssertFalse(SummaryProviderMigration.isNeeded(store))
        XCTAssertEqual(SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier(), secrets: vault).configuration,
                       SummaryConfiguration(enabled: true, agentCommand: "claude-agent-acp"))
    }

    func testALocalServerUserFindsTheSummaryOff() {
        // Earlier versions wrote no provider for the local server when it was never changed.
        let store = InMemorySettings(["summary.enabled": true, "summary.model": "qwen", "summary.reasoningDisabled": true])
        let settings = SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier())
        XCTAssertEqual(settings.configuration, SummaryConfiguration(enabled: false))
        XCTAssertFalse(SummaryProviderMigration.isNeeded(store))
    }

    func testAnAgentUserKeepsEverySetting() {
        let since = Date(timeIntervalSince1970: 1_000_000)
        let store = InMemorySettings(["summary.enabled": true, "summary.automatic": true, "summary.automatic.since": since,
                                      "summary.service": "agent", "summary.agent.command": "codex-acp", "summary.model.mistral": "mistral-small"])
        let vault = InMemorySecretVault([keyItem("mistral"): Data("key".utf8)])
        let settings = SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier(), secrets: vault)
        XCTAssertEqual(settings.configuration, SummaryConfiguration(enabled: true, agentCommand: "codex-acp"))
        XCTAssertEqual(settings.automaticSince, since)
        XCTAssertTrue(vault.stored.isEmpty, "A key stored for a provider no longer used is deleted too")
        XCTAssertFalse(SummaryProviderMigration.isNeeded(store))
    }

    func testLegacyClaudeMigratesToItsDetectedSourceAndKeepsTheModel() async throws {
        let legacy = ACPAgentPreset.claude.command
        let desktop = ACPAgentPreset.claudeDesktop.command
        let since = Date(timeIntervalSince1970: 1_000_000)
        let store = InMemorySettings(["summary.enabled": true, "summary.automatic": true, "summary.automatic.since": since,
                                      "summary.agent.command": legacy, "summary.agent.models": [legacy: "sonnet"]])
        let settings = SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier(), discovery: DesktopOnlyDiscovery())
        settings.checkAgent()
        for _ in 0..<1000 where settings.agentReadiness == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.agentReadiness, .ready)
        XCTAssertEqual(settings.configuration.agentCommand, desktop)
        XCTAssertEqual(settings.configuration.agentModel, "sonnet")
        XCTAssertEqual(store.value(.summaryAgentCommand), desktop)
        XCTAssertEqual(store.value(.summaryAgentModels), [desktop: "sonnet"])
        XCTAssertEqual(settings.automaticSince, since)
    }

    func testAProviderChosenWhileTheSummaryWasOffChangesNothingElse() {
        let store = InMemorySettings(["summary.service": "mistral"])
        XCTAssertFalse(SummaryProviderMigration.run(store: store, secrets: InMemorySecretVault()))
        XCTAssertFalse(store.value(.summaryEnabled))
        XCTAssertFalse(SummaryProviderMigration.isNeeded(store))
    }

    func testPreviewsAndChecksNeverMigrate() {
        let store = InMemorySettings(["summary.enabled": true, "summary.service": "openai"])
        let vault = InMemorySecretVault([keyItem("openai"): Data("key".utf8)])
        let settings = SummarySettings(store: store, usesSystem: false, notifier: RecordingNotifier(), secrets: vault)
        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(store.storedValue(forKey: "summary.service") as? String, "openai")
        XCTAssertEqual(vault.stored.count, 1)
    }

    func testAgentDetectionAsksTheInjectedDiscoveryOutsideDemo() async throws {
        let settings = SummarySettings(store: InMemorySettings(), usesSystem: false, notifier: RecordingNotifier(), discovery: FixedAgentDiscovery(["codex-acp"]))
        settings.isDemo = true
        // In demo, detection starts no work: there is nothing to wait for.
        settings.detectAgents()
        XCTAssertEqual(settings.detectedAgents, [])
        settings.isDemo = false
        settings.detectAgents()
        for _ in 0..<1000 where settings.detectedAgents.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.detectedAgents, ["codex-acp"])
    }

    func testInstallingAnAdapterConnectsTheAgent() async throws {
        let store = InMemorySettings()
        let settings = SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier(),
                                       discovery: FixedAgentDiscovery(["codex-acp"], installable: [ACPAgentPreset.claudeCode.command]))
        settings.detectAgents()
        for _ in 0..<1000 where settings.installableAgents.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.installableAgents, [ACPAgentPreset.claudeCode.command])
        settings.installAndUseAgent(ACPAgentPreset.claudeCode.command)
        for _ in 0..<1000 where !settings.enabled { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.detectedAgents, [ACPAgentPreset.claudeCode.command, "codex-acp"])
        XCTAssertEqual(settings.installableAgents, [])
        XCTAssertEqual(settings.configuration.agentCommand, ACPAgentPreset.claudeCode.command)
        XCTAssertNil(settings.installingAgent)
    }
}

private struct DesktopOnlyDiscovery: AgentDiscovery {
    func inventory() async -> AgentInventory {
        ACPAgentPreset.inventory(fromDetectionOutput: "claude-agent-acp\nhwyd-claude-desktop")
    }
    func installAdapter(for preset: ACPAgentPreset) async throws {}
    func needsSignIn(for preset: ACPAgentPreset) async -> Bool { false }
    func signIn(for preset: ACPAgentPreset) async throws {}
}

extension SummarySettingsTests {
    /// The values belong to each agent: switching agents keeps each one's choice.
    func testModelIsChosenForEachAgent() {
        let store = InMemorySettings(["summary.enabled": true, "summary.agent.command": ACPAgentPreset.claudeCode.command])
        let settings = SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier())
        settings.chooseModel("sonnet")
        XCTAssertEqual(settings.configuration.agentModel, "sonnet")
        settings.agentCommand = "codex-acp"
        XCTAssertNil(settings.configuration.agentModel, "Another agent keeps its own default")
        settings.chooseModel("b[low]")
        settings.agentCommand = ACPAgentPreset.claudeCode.command; settings.save()
        XCTAssertEqual(SummarySettings(store: store, usesSystem: true, notifier: RecordingNotifier()).configuration.agentModel, "sonnet")
        settings.chooseModel(nil)
        XCTAssertEqual(store.value(.summaryAgentModels), ["codex-acp": "b[low]"])
    }

    /// Once the chosen agent is ready, the settings ask it which models it offers.
    func testReadyAgentIsAskedForItsModels() async throws {
        let offer = AgentModels(models: [AgentModel(id: "opus", name: "Opus 5.5"), AgentModel(id: "sonnet", name: "Sonnet 5.5")], current: "opus")
        let settings = SummarySettings(store: InMemorySettings(["summary.enabled": true]), usesSystem: false, notifier: RecordingNotifier(),
                                       discovery: FixedAgentDiscovery([ACPAgentPreset.claudeCode.command]), modelCatalog: FixedAgentModelCatalog([ACPAgentPreset.claudeCode.command: offer]))
        settings.checkAgent()
        for _ in 0..<1000 where settings.modelOffer != .offered(offer) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.modelOffer, .offered(offer))
        settings.enabled = false
        settings.checkAgent()
        XCTAssertEqual(settings.modelOffer, .unknown, "Nothing is asked while summaries are off")
    }

    func testMissingAgentIsNotAskedForModels() async throws {
        let settings = SummarySettings(store: InMemorySettings(["summary.enabled": true]), usesSystem: false, notifier: RecordingNotifier(),
                                       discovery: FixedAgentDiscovery([]), modelCatalog: FixedAgentModelCatalog([ACPAgentPreset.claudeCode.command: AgentModels(models: [AgentModel(id: "a", name: "A")])]))
        settings.checkAgent()
        for _ in 0..<1000 where settings.agentReadiness == .unknown { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(settings.agentReadiness, .unavailable)
        XCTAssertEqual(settings.modelOffer, .unknown)
    }
}
