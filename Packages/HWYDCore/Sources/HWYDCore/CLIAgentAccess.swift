import Foundation

/// Runs the agents' own command line tools. The app uses `LoginShellCommands`; checks use a fake.
public protocol AgentCommands: Sendable {
    /// The executable named `name` on the user's `PATH`, or nil.
    func locate(_ name: String) async -> URL?
    /// Runs `executable` with `arguments`; the exit status and what it printed (stdout then stderr).
    func run(_ executable: URL, _ arguments: [String]) async throws -> (status: Int32, output: String)
}

/// HWYD's entry in an agent's MCP configuration, as the agent reports it.
public struct MCPServerEntry: Equatable, Sendable {
    public var command: String
    public var arguments: [String]
    public var enabled: Bool
    public init(command: String, arguments: [String] = [], enabled: Bool = true) { self.command = command; self.arguments = arguments; self.enabled = enabled }
}

/// An agent configured through its command line tool, which writes its own configuration
/// (`claude mcp add`, `codex mcp add`, `gemini mcp add`): HWYD never edits those files.
@MainActor public final class CLIAgentAccess: AgentAccess {
    public struct Agent: Sendable {
        public let id: String
        public let name: String
        public let executable: String
        /// HWYD's current entry, nil when there is none.
        public let read: @Sendable (_ commands: any AgentCommands, _ executable: URL, _ home: URL) async -> MCPServerEntry?
        public let add: @Sendable (_ helper: String) -> [String]
        public let remove: [String]
    }

    public nonisolated static let serverName = "hwyd"
    public let id: String
    public let name: String
    public let confirmsInAgent = false
    private let agent: Agent
    private let commands: any AgentCommands
    private let helper: URL
    private let home: URL

    /// - Parameter helper: the `hwyd-mcp` the agent runs: the running app's.
    public init(_ agent: Agent, commands: any AgentCommands, helper: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.agent = agent; self.commands = commands; self.helper = helper; self.home = home
        id = agent.id; name = agent.name
    }

    public func state() async -> AgentAccessState {
        guard let executable = await commands.locate(agent.executable) else { return .agentMissing }
        guard let entry = await agent.read(commands, executable, home) else { return helperUsable ? .available : .unsupportedLocation }
        guard entry.command == helper.path, entry.arguments.isEmpty else { return .outdated }
        return entry.enabled ? .granted : .disabled
    }

    public func detail(_ state: AgentAccessState, pending: Bool) -> String? {
        switch state {
        case .agentMissing: nil
        case .unsupportedLocation: String(localized: "Placez How Was Your Day dans le dossier Applications pour lui donner accès.", bundle: .hwyd)
        case .available: String(localized: "Toutes vos sessions \(name).", bundle: .hwyd)
        case .granted: String(localized: "Disponible dans vos nouvelles sessions \(name).", bundle: .hwyd)
        case .disabled: String(localized: "HWYD est désactivé dans la configuration de \(name).", bundle: .hwyd)
        case .outdated: String(localized: "Configuré par une ancienne version : réparer le met à jour.", bundle: .hwyd)
        }
    }

    public func grant() async throws {
        guard let executable = await commands.locate(agent.executable) else { throw AgentAccessFailure(String(localized: "\(name) est introuvable.", bundle: .hwyd)) }
        guard helperUsable else { throw AgentAccessFailure(String(localized: "Placez How Was Your Day dans le dossier Applications pour lui donner accès.", bundle: .hwyd)) }
        if await agent.read(commands, executable, home) != nil {
            let removed = try await commands.run(executable, agent.remove)
            guard removed.status == 0 else { throw failure(removed.output) }
        }
        let added = try await commands.run(executable, agent.add(helper.path))
        guard added.status == 0 else { throw failure(added.output) }
    }

    /// A helper the agent can keep running: not inside a translocated or missing app.
    private var helperUsable: Bool {
        !helper.path.contains("/AppTranslocation/") && FileManager.default.isExecutableFile(atPath: helper.path)
    }
    private func failure(_ output: String) -> AgentAccessFailure {
        let reason = output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last.map(String.init) ?? ""
        return AgentAccessFailure(String(localized: "\(name) n’a pas accepté la configuration : \(reason)", bundle: .hwyd))
    }
}

extension CLIAgentAccess.Agent {
    /// Claude Code, user scope: every project. Its entry lives in `~/.claude.json`.
    public static let claudeCode = Self(id: "claude-code", name: "Claude Code", executable: "claude",
        read: { _, _, home in Self.jsonEntry(home.appendingPathComponent(".claude.json")) },
        add: { ["mcp", "add", "--scope", "user", CLIAgentAccess.serverName, "--", $0] },
        remove: ["mcp", "remove", "--scope", "user", CLIAgentAccess.serverName])

    /// Codex, which reports its entry itself (`codex mcp get --json`).
    public static let codex = Self(id: "codex", name: "Codex", executable: "codex",
        read: { commands, executable, _ in
            guard let result = try? await commands.run(executable, ["mcp", "get", CLIAgentAccess.serverName, "--json"]), result.status == 0,
                  let start = result.output.firstIndex(of: "{"),
                  let object = try? JSONSerialization.jsonObject(with: Data(result.output[start...].utf8)) as? [String: Any],
                  let transport = object["transport"] as? [String: Any], let command = transport["command"] as? String else { return nil }
            return MCPServerEntry(command: command, arguments: transport["args"] as? [String] ?? [], enabled: object["enabled"] as? Bool ?? true)
        },
        add: { ["mcp", "add", CLIAgentAccess.serverName, "--", $0] },
        remove: ["mcp", "remove", CLIAgentAccess.serverName])

    /// Gemini CLI, user scope. Its entry lives in `~/.gemini/settings.json`.
    public static let geminiCLI = Self(id: "gemini-cli", name: "Gemini CLI", executable: "gemini",
        read: { _, _, home in Self.jsonEntry(home.appendingPathComponent(".gemini/settings.json")) },
        add: { ["mcp", "add", "--scope", "user", CLIAgentAccess.serverName, $0] },
        remove: ["mcp", "remove", "--scope", "user", CLIAgentAccess.serverName])

    public static let all = [claudeCode, codex, geminiCLI]

    /// `mcpServers.hwyd` of a JSON configuration, read leniently: the file is the agent's.
    static func jsonEntry(_ file: URL) -> MCPServerEntry? {
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = (object["mcpServers"] as? [String: Any])?[CLIAgentAccess.serverName] as? [String: Any] else { return nil }
        return MCPServerEntry(command: entry["command"] as? String ?? "", arguments: entry["args"] as? [String] ?? [],
                              enabled: !(entry["disabled"] as? Bool ?? false))
    }
}

/// The user's own `PATH` (`UserShellPath`) and their tools, run without a shell.
public struct LoginShellCommands: AgentCommands {
    public static let timeout: Duration = .seconds(60)
    public init() {}

    public func locate(_ name: String) async -> URL? {
        let path = AgentSearchPath.merge(shellPath: await UserShellPath.shared.value(), inherited: ProcessInfo.processInfo.environment["PATH"],
                                         home: FileManager.default.homeDirectoryForCurrentUser.path)
        return path.split(separator: ":").lazy.map { URL(fileURLWithPath: String($0)).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public func run(_ executable: URL, _ arguments: [String]) async throws -> (status: Int32, output: String) {
        let environment = AgentSearchPath.environment(shellPath: await UserShellPath.shared.value())
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process(), output = Pipe()
            process.executableURL = executable; process.arguments = arguments; process.environment = environment
            process.standardOutput = output; process.standardError = output; process.standardInput = FileHandle.nullDevice
            let collected = OutputBuffer()
            output.fileHandleForReading.readabilityHandler = { handle in collected.append(handle.availableData) }
            process.terminationHandler = { finished in
                output.fileHandleForReading.readabilityHandler = nil
                collected.append(output.fileHandleForReading.readDataToEndOfFile())
                continuation.resume(returning: (finished.terminationStatus, collected.text))
            }
            do { try process.run() } catch { continuation.resume(throwing: error); return }
            Task { try? await Task.sleep(for: Self.timeout); if process.isRunning { process.terminate() } }
        }
    }
}

private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ chunk: Data) { lock.lock(); data.append(chunk); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}
