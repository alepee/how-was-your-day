import Foundation

/// A model an ACP agent offers for its sessions, as the agent names it.
public struct AgentModel: Equatable, Hashable, Sendable, Identifiable {
    /// The value the agent expects back to select it.
    public let id: String
    public let name: String
    public let detail: String?
    public init(id: String, name: String, detail: String? = nil) { self.id = id; self.name = name; self.detail = detail }
}

/// The models an agent offers, and the one its sessions use when nothing is chosen.
public struct AgentModels: Equatable, Sendable {
    public var models: [AgentModel]
    /// The agent's own default, from its configuration; nil when it does not say.
    public var current: String?
    public init(models: [AgentModel], current: String? = nil) { self.models = models; self.current = current }
    public static let none = AgentModels(models: [])
}

/// The model choice a `session/new` result offers, and how to make it. ACP agents offer it as a
/// session config option of the `model` category (`session/set_config_option`); some still use the
/// earlier `models` field (`session/set_model`).
struct ACPModelChoice: Equatable {
    enum Selector: Equatable {
        case configOption(String)
        case setModel
    }
    let selector: Selector
    let offer: AgentModels

    /// Nil when the agent offers no choice of model.
    static func parse(_ result: [String: Any]) -> ACPModelChoice? {
        let options = result["configOptions"] as? [[String: Any]] ?? []
        if let option = options.first(where: { $0["category"] as? String == "model" && $0["type"] as? String == "select" })
            ?? options.first(where: { $0["id"] as? String == "model" && $0["type"] as? String == "select" }),
           let id = option["id"] as? String {
            let models = flatten(option["options"] as? [[String: Any]] ?? [])
            if !models.isEmpty {
                return ACPModelChoice(selector: .configOption(id), offer: AgentModels(models: models, current: option["currentValue"] as? String))
            }
        }
        if let legacy = result["models"] as? [String: Any] {
            let models = (legacy["availableModels"] as? [[String: Any]] ?? []).compactMap { entry -> AgentModel? in
                guard let id = entry["modelId"] as? String else { return nil }
                return AgentModel(id: id, name: entry["name"] as? String ?? id, detail: entry["description"] as? String)
            }
            if !models.isEmpty {
                return ACPModelChoice(selector: .setModel, offer: AgentModels(models: models, current: legacy["currentModelId"] as? String))
            }
        }
        return nil
    }

    /// Select options come as a flat list or in groups.
    private static func flatten(_ entries: [[String: Any]]) -> [AgentModel] {
        entries.flatMap { entry -> [AgentModel] in
            if let group = entry["options"] as? [[String: Any]] { return flatten(group) }
            guard let value = entry["value"] as? String else { return [] }
            return [AgentModel(id: value, name: entry["name"] as? String ?? value, detail: entry["description"] as? String)]
        }
    }

    /// The request that selects `model` in the session; nil when the agent does not offer it.
    func request(selecting model: String, session: String) -> (method: String, params: [String: Any])? {
        guard offer.models.contains(where: { $0.id == model }) else { return nil }
        switch selector {
        case .configOption(let id): return ("session/set_config_option", ["sessionId": session, "configId": id, "value": model])
        case .setModel: return ("session/set_model", ["sessionId": session, "modelId": model])
        }
    }

    /// How the provenance names a model: its name, or, for an entry that stands for the agent's
    /// default ("Default (recommended)"), the model its description names.
    func label(of model: String?) -> String? {
        guard let model, let entry = offer.models.first(where: { $0.id == model }) else { return model }
        if entry.id == "default", let detail = entry.detail, !detail.isEmpty { return detail }
        return entry.name
    }
}

/// Lists the models an agent offers, for the settings to let the user choose one.
public protocol AgentModelCatalog: Sendable {
    /// Starts the agent, opens a session without sending anything, and reads the models it offers.
    /// `AgentModels.none` when it offers no choice. Throws when the agent cannot start.
    func models(command: String, directory: String) async throws -> AgentModels
}

/// Answers fixed models: previews, tests, and modes that must not start a process.
public struct FixedAgentModelCatalog: AgentModelCatalog {
    let offers: [String: AgentModels]
    public init(_ offers: [String: AgentModels] = [:]) { self.offers = offers }
    public func models(command: String, directory: String) async throws -> AgentModels { offers[command] ?? .none }
}

/// Asks the agent itself, started as a summary would start it.
public struct ACPAgentModelCatalog: AgentModelCatalog {
    let shellPath: @Sendable () async -> String?
    public init(shellPath: @escaping @Sendable () async -> String? = { await UserShellPath.shared.value() }) { self.shellPath = shellPath }
    public func models(command: String, directory: String) async throws -> AgentModels {
        try await ACPSummaryAgent.models(command: command, workingDirectory: URL(fileURLWithPath: (directory as NSString).expandingTildeInPath, isDirectory: true),
                                         shellPath: await shellPath())
    }
}
