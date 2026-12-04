import Combine
import Foundation

/// The summary settings shown in the app, their persistence, and the detected ACP agents.
/// Produces the `SummaryConfiguration` a summarizer is made from.
@MainActor public final class SummarySettings: ObservableObject {
    /// Turning it on is the opt-in: nothing is handed to an agent before.
    @Published public var enabled: Bool
    /// Starts the summary on its own once a session is ready. Off by default. Turning it on dates
    /// it, so the sessions already recorded are never handed to an agent without a click.
    @Published public var automatic: Bool {
        didSet { if automatic != oldValue { automaticSince = automatic ? Date() : nil } }
    }
    /// When `automatic` was turned on; nil while it is off.
    @Published public private(set) var automaticSince: Date?
    /// The command that starts an ACP agent, run through a login shell, and its working directory.
    @Published public var agentCommand: String
    @Published public var agentDirectory: String
    /// Commands of the known ACP agents installed on this Mac.
    @Published public private(set) var detectedAgents: [String] = []
    /// Agents whose tool is installed but not their ACP adapter.
    @Published public private(set) var installableAgents: [String] = []
    /// The agent being set up right now: its adapter installs, or it waits for the user to sign in.
    @Published public private(set) var installingAgent: String?
    /// The agent waiting for the user to sign in, in the browser.
    @Published public private(set) var signingInAgent: String?
    /// The chosen agent must be signed in before it can write a summary (`checkSignIn()`).
    @Published public private(set) var agentNeedsSignIn = false
    private var setupTask: Task<Void, Never>?
    private var signInCheck: Task<Void, Never>?
    /// Demo mode: nothing is saved, no process starts.
    public var isDemo = false
    /// Tells the user about adapter installation failures.
    private let notifier: any UserNotifier

    private let store: SettingsStore
    /// False for previews and tests: preferences stay untouched.
    private let usesSystem: Bool
    private let discovery: any AgentDiscovery

    /// `secrets` is where earlier versions kept the hosted providers' API keys, deleted on upgrade.
    public init(store: SettingsStore, usesSystem: Bool, notifier: any UserNotifier, discovery: any AgentDiscovery = FixedAgentDiscovery(),
                secrets: any SecretVault = InMemorySecretVault()) {
        if usesSystem { SummaryProviderMigration.run(store: store, secrets: secrets) }
        self.store = store; self.usesSystem = usesSystem; self.notifier = notifier; self.discovery = discovery
        enabled = store.value(.summaryEnabled)
        let automatic = store.value(.summaryAutomatic)
        self.automatic = automatic
        automaticSince = automatic ? store.value(.summaryAutomaticSince) ?? Date() : nil
        agentCommand = store.value(.summaryAgentCommand)
        agentDirectory = store.value(.summaryAgentDirectory)
    }

    /// Every summary setting as one value, read by the summarizer.
    public var configuration: SummaryConfiguration {
        SummaryConfiguration(enabled: enabled, agentCommand: agentCommand, agentDirectory: agentDirectory)
    }

    public func save() {
        guard !isDemo, usesSystem else { return }
        store.set(enabled, for: .summaryEnabled)
        store.set(automatic, for: .summaryAutomatic)
        store.set(automaticSince, for: .summaryAutomaticSince)
        store.set(agentCommand, for: .summaryAgentCommand)
        store.set(agentDirectory, for: .summaryAgentDirectory)
    }

    /// Hands the summaries to an installed agent: the agent provider with this command, summaries on
    /// and started on their own for the sessions recorded from now on. HWYD gives the agent its own
    /// access to the session at each summary; nothing else is set up.
    public func useAgent(_ command: String) {
        agentCommand = command
        enabled = true
        automatic = true
        save()
    }

    /// Looks for the known ACP agents, once. Previews and tests inject a discovery that starts no process.
    public func detectAgents() {
        guard !isDemo, detectedAgents.isEmpty else { return }
        let discovery = discovery
        Task { show(await discovery.inventory()) }
    }
    private func show(_ inventory: AgentInventory) {
        detectedAgents = inventory.ready; installableAgents = inventory.installable
    }

    /// Connects an installed agent: signs it in first when it needs it, then hands it the summaries.
    public func connectAgent(_ command: String) {
        guard !isDemo, let preset = ACPAgentPreset.preset(for: command) else { useAgent(command); return }
        setUp(command) { settings in
            if await settings.signIn(preset) { settings.useAgent(command) }
        }
    }

    /// Installs the agent's ACP adapter, signs it in when it needs it, then hands it the summaries.
    /// Says why when it cannot.
    public func installAndUseAgent(_ command: String) {
        guard !isDemo, let preset = ACPAgentPreset.preset(for: command) else { return }
        setUp(command) { settings in
            do {
                try await settings.discovery.installAdapter(for: preset)
                settings.show(await settings.discovery.inventory())
                if settings.detectedAgents.contains(command) {
                    if await settings.signIn(preset) { settings.useAgent(command) }
                } else if let manual = preset.adapterInstallCommand {
                    settings.notifier.notify(.error(String(localized: "L’adaptateur de \(preset.name) reste introuvable. Lancez dans un terminal : \(manual)", bundle: .hwyd)))
                }
            } catch where !Task.isCancelled { settings.notifier.notify(.error(error.localizedDescription)) }
            catch {}
        }
    }

    /// Signs the chosen agent in, without changing any other setting.
    public func signInAgent() {
        guard !isDemo, let preset = ACPAgentPreset.preset(for: agentCommand) else { return }
        setUp(preset.command) { settings in _ = await settings.signIn(preset) }
    }

    /// Stops the setup under way, such as a sign-in the user gave up in the browser.
    public func cancelAgentSetup() { setupTask?.cancel() }

    /// Runs one agent setup at a time, shown as `installingAgent` until it ends.
    private func setUp(_ command: String, _ work: @escaping @MainActor (SummarySettings) async -> Void) {
        guard installingAgent == nil else { return }
        installingAgent = command
        setupTask = Task { [weak self] in
            guard let self else { return }
            await work(self)
            installingAgent = nil
            setupTask = nil
        }
    }

    /// Finds out whether the chosen agent must be signed in, for the settings to offer it. Only
    /// while summaries are on: the default agent of a user who never chose one is not asked.
    public func checkSignIn() {
        signInCheck?.cancel()
        guard !isDemo, enabled, let preset = ACPAgentPreset.preset(for: agentCommand) else { agentNeedsSignIn = false; return }
        let discovery = discovery
        signInCheck = Task {
            let needed = await discovery.needsSignIn(for: preset)
            guard !Task.isCancelled else { return }
            agentNeedsSignIn = needed
        }
    }

    /// Signs the agent in when it needs it. False when it is still not signed in, with the reason
    /// told unless the user cancelled.
    private func signIn(_ preset: ACPAgentPreset) async -> Bool {
        guard await discovery.needsSignIn(for: preset), !Task.isCancelled else { return !Task.isCancelled }
        signingInAgent = preset.command
        defer { signingInAgent = nil }
        do {
            try await discovery.signIn(for: preset)
            signInCheck?.cancel()
            if preset.command == agentCommand { agentNeedsSignIn = false }
            return true
        } catch {
            if !Task.isCancelled { notifier.notify(.error(error.localizedDescription)) }
            return false
        }
    }
}
