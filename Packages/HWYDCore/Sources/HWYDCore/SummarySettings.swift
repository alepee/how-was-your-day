import Combine
import Foundation

/// Whether the chosen agent can write a summary on this Mac.
public enum AgentReadiness: Equatable, Sendable {
    /// Not known yet: summaries are off, examples are shown, a check runs, or the command is not a known agent.
    case unknown
    case ready
    /// Its tool is here but not its adapter: HWYD can install it.
    case installable
    /// Installed, but not signed in to the user's account.
    case needsSignIn
    /// Neither the agent nor what HWYD needs to install it is on this Mac.
    case unavailable
}

/// What the settings know of the models the chosen agent offers.
public enum AgentModelOffer: Equatable, Sendable {
    /// Not asked: summaries are off, examples are shown, or the agent is not ready.
    case unknown
    case loading
    /// What the agent answered; no models when it offers no choice.
    case offered(AgentModels)
    /// The agent could not be asked.
    case failed
}

/// The summary settings shown in the app, their persistence, and the detected ACP agents.
/// Produces the `SummaryConfiguration` a summarizer is made from.
@MainActor public final class SummarySettings: ObservableObject {
    /// Turning it on is the opt-in: nothing is handed to an agent before.
    @Published public var enabled: Bool
    /// Starts the summary on its own once a session is ready. Off by default. Turning it on dates
    /// it, so the sessions already recorded are never handed to an agent without a click.
    @Published public var suggestTrim: Bool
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
    /// Whether the chosen agent can write a summary on this Mac (`checkAgent()`), for the settings
    /// to offer the step that is missing.
    @Published public private(set) var agentReadiness: AgentReadiness = .unknown
    /// The models the chosen agent offers (`loadModels()`).
    @Published public private(set) var modelOffer: AgentModelOffer = .unknown
    /// The model chosen for each agent command. The values belong to each agent.
    @Published public private(set) var agentModels: [String: String]
    private var modelOfferCommand: String?
    private var modelLoad: Task<Void, Never>?
    private var setupTask: Task<Void, Never>?
    private var agentCheck: Task<Void, Never>?
    /// Demo mode: nothing is saved, no process starts.
    public var isDemo = false
    /// Tells the user about adapter installation failures.
    private let notifier: any UserNotifier

    private let store: SettingsStore
    /// False for previews and tests: preferences stay untouched.
    private let usesSystem: Bool
    private let discovery: any AgentDiscovery
    private let modelCatalog: any AgentModelCatalog

    /// `secrets` is where earlier versions kept the hosted providers' API keys, deleted on upgrade.
    public init(store: SettingsStore, usesSystem: Bool, notifier: any UserNotifier, discovery: any AgentDiscovery = FixedAgentDiscovery(),
                modelCatalog: any AgentModelCatalog = FixedAgentModelCatalog(), secrets: any SecretVault = InMemorySecretVault()) {
        if usesSystem { SummaryProviderMigration.run(store: store, secrets: secrets) }
        self.store = store; self.usesSystem = usesSystem; self.notifier = notifier; self.discovery = discovery
        self.modelCatalog = modelCatalog
        let enabled = store.value(.summaryEnabled)
        self.enabled = enabled
        suggestTrim = store.value(.suggestTrim)
        let automatic = store.value(.summaryAutomatic)
        self.automatic = automatic
        automaticSince = automatic ? store.value(.summaryAutomaticSince) ?? Date() : nil
        // Earlier versions also used the combined Claude command as their implicit default.
        agentCommand = enabled && !store.contains(.summaryAgentCommand) && usesSystem
            ? ACPAgentPreset.claude.command : store.value(.summaryAgentCommand)
        agentDirectory = store.value(.summaryAgentDirectory)
        agentModels = store.value(.summaryAgentModels)
    }

    private var commandKey: String { agentCommand.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The model chosen for the current agent; nil keeps the agent's own default.
    public var agentModel: String? { agentModels[commandKey] }
    /// Chooses the model of the current agent, or its own default with nil, and saves it.
    public func chooseModel(_ model: String?) {
        agentModels[commandKey] = model
        save()
    }

    /// Every summary setting as one value, read by the summarizer.
    public var configuration: SummaryConfiguration {
        SummaryConfiguration(enabled: enabled, agentCommand: agentCommand, agentDirectory: agentDirectory, agentModel: agentModel)
    }

    public func save() {
        guard !isDemo, usesSystem else { return }
        store.set(enabled, for: .summaryEnabled)
        store.set(suggestTrim, for: .suggestTrim)
        store.set(automatic, for: .summaryAutomatic)
        store.set(automaticSince, for: .summaryAutomaticSince)
        store.set(agentCommand, for: .summaryAgentCommand)
        store.set(agentDirectory, for: .summaryAgentDirectory)
        store.set(agentModels, for: .summaryAgentModels)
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
        let legacy = ACPAgentPreset.claude.command
        guard commandKey == legacy, let command = inventory.preferredClaudeCommand else { return }
        agentModels[command] = agentModels[command] ?? agentModels[legacy]
        agentModels[legacy] = nil
        agentCommand = command
        save()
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
                } else { settings.tellAdapterMissing(preset) }
            } catch where !Task.isCancelled { settings.notifier.notify(.error(error.localizedDescription)) }
            catch {}
        }
    }

    /// Makes the chosen agent ready, from the settings: installs its adapter when it is missing,
    /// then signs it in when it needs it. Changes no other setting.
    public func setUpChosenAgent() {
        guard !isDemo, let preset = ACPAgentPreset.preset(for: agentCommand) else { return }
        setUp(preset.command) { settings in
            do {
                if settings.agentReadiness == .installable { try await settings.discovery.installAdapter(for: preset) }
                settings.show(await settings.discovery.inventory())
                if settings.detectedAgents.contains(preset.command) { _ = await settings.signIn(preset) }
                else { settings.tellAdapterMissing(preset) }
            } catch where !Task.isCancelled { settings.notifier.notify(.error(error.localizedDescription)) }
            catch {}
            settings.checkAgent()
        }
    }

    /// The adapter was installed, yet the agent is still not found.
    private func tellAdapterMissing(_ preset: ACPAgentPreset) {
        notifier.notify(.error(preset.adapterInstallCommand.map {
            String(localized: "L’adaptateur de \(preset.name) reste introuvable. Lancez dans un terminal : \($0)", bundle: .hwyd)
        } ?? String(localized: "L’adaptateur de \(preset.name) reste introuvable après son installation. Quittez puis rouvrez HWYD, et réessayez.", bundle: .hwyd)))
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

    /// Finds out whether the chosen agent can write a summary: installed, signed in, or what is
    /// missing. Only while summaries are on, for a known agent; the agents are looked for again,
    /// since the user may have installed one since.
    public func checkAgent() {
        agentCheck?.cancel()
        // What was shown belongs to the agent checked before, or to a state since changed. Only a real change
        // is published: the settings call this while laying out, and a needless change lays them out again.
        if agentReadiness != .unknown { agentReadiness = .unknown }
        guard !isDemo, enabled else { forgetModels(); return }
        // A command HWYD does not know is asked directly: there is nothing to check before.
        guard let chosen = ACPAgentPreset.preset(for: commandKey) else { loadModels(); return }
        if modelOfferCommand != commandKey { forgetModels() }
        let discovery = discovery
        agentCheck = Task {
            let inventory = await discovery.inventory()
            let preset = chosen == .claude
                ? inventory.preferredClaudeCommand.flatMap(ACPAgentPreset.preset(for:)) ?? chosen : chosen
            let readiness: AgentReadiness
            if inventory.ready.contains(preset.command) {
                readiness = await discovery.needsSignIn(for: preset) ? .needsSignIn : .ready
            } else {
                readiness = inventory.installable.contains(preset.command) ? .installable : .unavailable
            }
            guard !Task.isCancelled else { return }
            show(inventory)
            agentReadiness = readiness
            if readiness == .ready { loadModels() } else { forgetModels() }
        }
    }

    /// Asks the chosen agent which models it offers, once per agent unless `again`. The agent
    /// starts and opens a session, without receiving anything.
    public func loadModels(again: Bool = false) {
        let command = commandKey
        guard !isDemo, enabled, !command.isEmpty else { forgetModels(); return }
        if !again, modelOfferCommand == command, modelOffer != .failed, modelOffer != .unknown { return }
        modelLoad?.cancel()
        modelOfferCommand = command
        modelOffer = .loading
        let catalog = modelCatalog, directory = agentDirectory
        modelLoad = Task {
            let offer: AgentModelOffer
            do { offer = .offered(try await catalog.models(command: command, directory: directory)) } catch { offer = .failed }
            guard !Task.isCancelled, modelOfferCommand == command else { return }
            modelOffer = offer
        }
    }

    private func forgetModels() {
        modelLoad?.cancel()
        if modelOffer != .unknown { modelOffer = .unknown }
        if modelOfferCommand != nil { modelOfferCommand = nil }
    }

    /// Signs the agent in when it needs it. False when it is still not signed in, with the reason
    /// told unless the user cancelled.
    private func signIn(_ preset: ACPAgentPreset) async -> Bool {
        guard await discovery.needsSignIn(for: preset), !Task.isCancelled else { return !Task.isCancelled }
        signingInAgent = preset.command
        defer { signingInAgent = nil }
        do {
            try await discovery.signIn(for: preset)
            if enabled, preset.command == agentCommand { checkAgent() }
            return true
        } catch {
            if !Task.isCancelled { notifier.notify(.error(error.localizedDescription)) }
            return false
        }
    }
}
