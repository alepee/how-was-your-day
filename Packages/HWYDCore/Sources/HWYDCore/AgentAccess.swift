import Foundation

/// Where one of the user's agents stands with HWYD's read-only MCP server.
public enum AgentAccessState: Equatable, Sendable {
    /// The agent is not on this Mac.
    case agentMissing
    /// The agent is here but HWYD cannot give it access from where the app is installed.
    case unsupportedLocation
    /// The agent can be given access.
    case available
    /// The agent reads HWYD.
    case granted
    /// HWYD is added to the agent but turned off there.
    case disabled
    /// HWYD is added to the agent with another command or arguments, for instance from an earlier
    /// version: giving access again repairs it.
    case outdated
}

/// One agent that can read HWYD. Each integration finds out its own state and gives access its
/// own way; the app only asks (see docs/architecture.md § Agent access).
@MainActor public protocol AgentAccess: AnyObject {
    var id: String { get }
    var name: String { get }
    /// Whether the agent itself asks the user to confirm after `grant()`.
    var confirmsInAgent: Bool { get }
    func state() async -> AgentAccessState
    /// One line on where the access applies or what to do, for a state; nil when there is nothing to say.
    func detail(_ state: AgentAccessState, pending: Bool) -> String?
    /// Gives access, or repairs an outdated one. It may finish in the agent, which then asks the user to confirm.
    func grant() async throws
}

public struct AgentAccessFailure: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Claude Desktop, for its conversations and the Cowork tasks it starts: HWYD's extension
/// (`hwyd.mcpb`, built by scripts/make-mcpb.py) runs the `hwyd-mcp` of the app in /Applications.
@MainActor public final class ClaudeDesktopAccess: AgentAccess {
    /// The extension's identity in its manifest. Claude Desktop derives the installed id from it,
    /// dropping accented letters (`local.mcpb.antoine-lpe.hwyd`), so it is found by its manifest.
    public static let manifestName = "hwyd"
    public static let manifestAuthor = "Antoine Lépée" // l10n:ignore (manifest identity)
    /// Where the bundle sends Claude Desktop: the helper of the app installed in /Applications.
    public static let installedApp = URL(fileURLWithPath: "/Applications/How Was Your Day.app", isDirectory: true)

    public let id = "claude-desktop"
    public let name = "Claude Desktop"
    public let confirmsInAgent = true
    private let support: URL
    private let desktopInstalled: () -> Bool
    private let appBundle: URL
    public let bundle: URL
    private let open: (URL) throws -> Void

    /// - Parameters:
    ///   - support: Claude Desktop's data folder, `~/Library/Application Support/Claude`.
    ///   - desktopInstalled: whether the Claude Desktop app is on this Mac.
    ///   - appBundle: the running HWYD app, which carries `Contents/Resources/hwyd.mcpb`.
    ///   - bundle: the extension file; `Contents/Resources/hwyd.mcpb` of `appBundle` unless a check gives another.
    ///   - open: opens the bundle in Claude Desktop, which shows its own install confirmation.
    public init(support: URL, desktopInstalled: @escaping () -> Bool, appBundle: URL, bundle: URL? = nil, open: @escaping (URL) throws -> Void) {
        self.support = support; self.desktopInstalled = desktopInstalled; self.appBundle = appBundle
        self.bundle = bundle ?? appBundle.appendingPathComponent("Contents/Resources/hwyd.mcpb"); self.open = open
    }

    public func state() async -> AgentAccessState { currentState() }
    private func currentState() -> AgentAccessState {
        guard desktopInstalled() else { return .agentMissing }
        if let id = installedID() { return enabled(id) ? .granted : .disabled }
        let inApplications = appBundle.standardizedFileURL.path == Self.installedApp.path
        guard inApplications, FileManager.default.fileExists(atPath: bundle.path) else { return .unsupportedLocation }
        return .available
    }

    public func detail(_ state: AgentAccessState, pending: Bool) -> String? { Self.describe(state, pending: pending) }
    public nonisolated static func describe(_ state: AgentAccessState, pending: Bool) -> String? {
        switch state {
        case .agentMissing: nil
        case .unsupportedLocation: String(localized: "Placez How Was Your Day dans le dossier Applications pour lui donner accès.", bundle: .hwyd)
        case .available where pending: String(localized: "Confirmez l’installation dans Claude Desktop, puis revenez ici.", bundle: .hwyd)
        case .available: String(localized: "Conversations et tâches Cowork lancées depuis l’app Claude Desktop.", bundle: .hwyd)
        case .granted: String(localized: "Pour retirer l’accès : Réglages › Extensions de Claude Desktop.", bundle: .hwyd)
        case .disabled: String(localized: "Réactivez How Was Your Day dans Réglages › Extensions de Claude Desktop.", bundle: .hwyd)
        case .outdated: nil
        }
    }

    public func grant() async throws {
        guard currentState() == .available else { throw AgentAccessFailure(String(localized: "Claude Desktop ne peut pas recevoir l’accès pour l’instant.", bundle: .hwyd)) }
        try open(bundle)
    }

    /// The folder name Claude Desktop gave HWYD's extension, found by reading the installed
    /// manifests: Desktop's own files, read leniently since their format is not a contract.
    private func installedID() -> String? {
        let extensions = support.appendingPathComponent("Claude Extensions", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: extensions.path)) ?? []
        return folders.sorted().first { folder in
            let manifest = extensions.appendingPathComponent(folder).appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifest),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return object["name"] as? String == Self.manifestName && (object["author"] as? [String: Any])?["name"] as? String == Self.manifestAuthor
        }
    }

    /// Turned off in Claude Desktop's settings; on when Desktop wrote nothing.
    private func enabled(_ id: String) -> Bool {
        let settings = support.appendingPathComponent("Claude Extensions Settings").appendingPathComponent(id + ".json")
        guard let data = try? Data(contentsOf: settings),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
        return object["isEnabled"] as? Bool ?? true
    }
}

/// A fixed state, for previews, snapshots and checks: nothing on the Mac is read or opened.
@MainActor public final class FixedAgentAccess: AgentAccess {
    public let id: String
    public let name: String
    public var current: AgentAccessState
    public let confirmsInAgent: Bool
    public private(set) var grants = 0
    private let describe: @Sendable (AgentAccessState, Bool) -> String?
    public init(id: String, name: String, state: AgentAccessState, confirmsInAgent: Bool = false,
                describe: @escaping @Sendable (AgentAccessState, Bool) -> String? = { _, _ in nil }) {
        self.id = id; self.name = name; current = state; self.confirmsInAgent = confirmsInAgent; self.describe = describe
    }
    public func state() async -> AgentAccessState { current }
    public func detail(_ state: AgentAccessState, pending: Bool) -> String? { describe(state, pending) }
    public func grant() async throws { grants += 1 }
}

/// The configuration a stdio MCP client needs to read HWYD, for agents HWYD does not set up itself.
public enum MCPClientConfiguration {
    public static func json(helper: URL) -> String {
        let object: [String: Any] = ["mcpServers": ["hwyd": ["command": helper.path]]]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
