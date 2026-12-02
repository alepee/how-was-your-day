import Combine
import Foundation

/// The summary settings shown in the app, their persistence, and the detected ACP agents.
/// Produces the `SummaryConfiguration` a summarizer is made from.
@MainActor public final class SummarySettings: ObservableObject {
    /// Turning it on is the opt-in: nothing is handed to an agent before.
    @Published public var enabled: Bool {
        didSet { if enabled { providerRemoved = false } }
    }
    /// Starts the summary on its own once a session is ready. Off by default. Turning it on dates
    /// it, so the sessions already recorded are never handed to an agent without a click.
    @Published public var automatic: Bool {
        didSet { if automatic != oldValue { automaticSince = automatic ? Date() : nil } }
    }
    /// When `automatic` was turned on; nil while it is off.
    @Published public private(set) var automaticSince: Date?
    /// The upgrade turned the summary off because its provider (local server or hosted API) was removed.
    @Published public private(set) var providerRemoved: Bool
    /// The command that starts an ACP agent, run through a login shell, and its working directory.
    @Published public var agentCommand: String
    @Published public var agentDirectory: String
    /// Commands of the known ACP agents installed on this Mac.
    @Published public private(set) var detectedAgents: [String] = []
    /// Agents whose tool is installed but not their ACP adapter.
    @Published public private(set) var installableAgents: [String] = []
    /// The agent whose adapter installs right now.
    @Published public private(set) var installingAgent: String?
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
        providerRemoved = store.value(.summaryProviderRemoved)
        agentCommand = store.value(.summaryAgentCommand)
        agentDirectory = store.value(.summaryAgentDirectory)
    }

    /// Every summary setting as one value, read by the summarizer.
    public var configuration: SummaryConfiguration {
        SummaryConfiguration(enabled: enabled, agentCommand: agentCommand, agentDirectory: agentDirectory, providerRemoved: providerRemoved)
    }

    public func save() {
        guard !isDemo, usesSystem else { return }
        store.set(enabled, for: .summaryEnabled)
        store.set(automatic, for: .summaryAutomatic)
        store.set(automaticSince, for: .summaryAutomaticSince)
        if providerRemoved { store.set(true, for: .summaryProviderRemoved) } else { store.remove(.summaryProviderRemoved) }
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

    /// Installs the agent's ACP adapter, then hands it the summaries. Says why when it cannot.
    public func installAndUseAgent(_ command: String) {
        guard !isDemo, installingAgent == nil, let preset = ACPAgentPreset.preset(for: command) else { return }
        installingAgent = command
        let discovery = discovery
        Task {
            defer { installingAgent = nil }
            do {
                try await discovery.installAdapter(for: preset)
                show(await discovery.inventory())
                if detectedAgents.contains(command) { useAgent(command) }
                else if let manual = preset.adapterInstallCommand {
                    notifier.notify(.error(String(localized: "L’adaptateur de \(preset.name) reste introuvable. Lancez dans un terminal : \(manual)", bundle: .hwyd)))
                }
            } catch { notifier.notify(.error(error.localizedDescription)) }
        }
    }
}
