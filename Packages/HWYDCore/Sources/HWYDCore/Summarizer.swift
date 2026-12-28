import Foundation

/// Every summary setting, as one value. The app builds it from its preferences; a `Summarizer`
/// is made from it and owns what the settings mean.
public struct SummaryConfiguration: Equatable, Sendable {
    public var enabled: Bool
    /// Command that starts an ACP agent, run through a login shell, and its working directory.
    public var agentCommand: String
    public var agentDirectory: String
    /// The model the agent uses for summaries, among those it offers; nil keeps the agent's own default.
    public var agentModel: String?

    public init(enabled: Bool = false, agentCommand: String = ACPAgentPreset.claudeCode.command, agentDirectory: String = "~", agentModel: String? = nil) {
        self.enabled = enabled; self.agentCommand = agentCommand; self.agentDirectory = agentDirectory; self.agentModel = agentModel
    }
}

/// Why a summary cannot run with the current configuration. Thrown by `Summarizer.summarize`
/// when it is called anyway.
public enum SummaryUnavailability: LocalizedError, Equatable, Sendable {
    /// The summary is turned off in the settings.
    case disabled
    case agentCommandMissing

    public var errorDescription: String? {
        switch self {
        case .disabled: String(localized: "Choisissez un agent dans les réglages pour générer une synthèse.", bundle: .hwyd)
        case .agentCommandMissing: AgentSummaryFailure.commandMissing.errorDescription
        }
    }
}

/// A summarizer is `ready` or `unavailable`; the app combines it with the work coordinator, which
/// adds `busy` while other heavy work runs (`Availability.combined(with:)`).
public typealias SummaryAvailability = Availability<SummaryUnavailability>

/// What the summary tab tells the user about a summarizer: where the draft is written and what
/// leaves the Mac. Each implementation states its own; views only display it.
public struct SummaryDisclosure: Equatable, Sendable {
    /// One line under the summary controls.
    public let label: String
    /// Explanation shown before the first summary of a session.
    public let detail: String
    public init(label: String, detail: String) { self.label = label; self.detail = detail }
}

/// Writes the summary of a recording. Each implementation decides from its own configuration
/// whether it can run; callers ask `availability` to explain, and only ever call `summarize`.
public protocol Summarizer: Sendable {
    var availability: SummaryAvailability { get }
    /// Where the draft is written and what leaves the Mac, in the user's language.
    var disclosure: SummaryDisclosure { get }
    /// Summarizes the recording as it is given. Throws `SummaryUnavailability` when not ready,
    /// and `CancellationError` (or a cancelled `URLError`) when the task is cancelled.
    func summarize(_ recording: Recording, progress: @escaping @Sendable (SummaryProgress) async -> Void) async throws -> SummaryProvenance
    /// Set when this adapter refuses every request in the current mode (the examples), whatever
    /// its availability says, with the
    /// reason told to the user before any work is queued. Nil for a working service.
    var refusal: WorkRefusal? { get }
}
extension Summarizer { public var refusal: WorkRefusal? { nil } }

extension Summarizer {
    func requireReady() throws {
        if case .unavailable(let reason) = availability { throw reason }
    }
}

/// What the summarizers need from the host, beyond the configuration.
public struct SummarizerEnvironment: Sendable {
    /// The HWYD data directory, the store handed to the agent.
    public var dataDirectory: URL
    /// The `hwyd-mcp` helper handed to an ACP agent.
    public var mcpExecutable: URL
    /// Language summaries are written in: the user's language preference.
    public var language: SummaryLanguage
    /// The user's shell `PATH`, for starting an ACP agent (`UserShellPath`). Nil keeps the usual install locations only.
    public var agentShellPath: @Sendable () async -> String?
    /// The text displayed in the images of a session's notes, by image. It may read the images not read yet first.
    public var noteImageTexts: @Sendable (Recording) async -> [UUID: String]

    public init(dataDirectory: URL, mcpExecutable: URL, language: SummaryLanguage = .current,
                agentShellPath: @escaping @Sendable () async -> String? = { nil },
                noteImageTexts: @escaping @Sendable (Recording) async -> [UUID: String] = { _ in [:] }) {
        self.dataDirectory = dataDirectory; self.mcpExecutable = mcpExecutable; self.language = language
        self.agentShellPath = agentShellPath; self.noteImageTexts = noteImageTexts
    }
}

/// Chooses the summarizer for a configuration. The only place that knows which implementation serves which setting.
public enum SummarizerFactory {
    public static func make(_ configuration: SummaryConfiguration, environment: SummarizerEnvironment) -> any Summarizer {
        guard configuration.enabled else { return UnavailableSummarizer(reason: .disabled) }
        return AgentSummarizer(command: configuration.agentCommand, directory: configuration.agentDirectory, model: configuration.agentModel,
                               environment: environment)
    }
}

/// Null object for a summary that cannot run at all, such as when the feature is off.
public struct UnavailableSummarizer: Summarizer {
    public let reason: SummaryUnavailability
    public init(reason: SummaryUnavailability) { self.reason = reason }
    public var availability: SummaryAvailability { .unavailable(reason) }
    /// No agent is chosen: the line claims no location, the detail says what is missing.
    public var disclosure: SummaryDisclosure {
        SummaryDisclosure(label: String(localized: "Brouillon à relire", bundle: .hwyd), detail: reason.localizedDescription)
    }
    public func summarize(_ recording: Recording, progress: @escaping @Sendable (SummaryProgress) async -> Void) async throws -> SummaryProvenance {
        throw reason
    }
}

/// ACP agent (Claude Code, Codex…) started in a working directory, with a restricted `hwyd-mcp`.
public struct AgentSummarizer: Summarizer {
    public let command: String
    public let directory: String
    public let model: String?
    let environment: SummarizerEnvironment

    public init(command: String, directory: String, model: String? = nil, environment: SummarizerEnvironment) {
        self.command = command; self.directory = directory; self.model = model; self.environment = environment
    }

    public var availability: SummaryAvailability {
        command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .unavailable(.agentCommandMissing) : .ready
    }
    public var disclosure: SummaryDisclosure {
        SummaryDisclosure(label: String(localized: "Brouillon de votre agent, à relire", bundle: .hwyd),
                          detail: String(localized: "Votre agent ACP rédigera la synthèse à partir de vos notes, de leurs images, du transcript et de son propre contexte.", bundle: .hwyd))
    }
    var workingDirectory: URL { URL(fileURLWithPath: (directory as NSString).expandingTildeInPath, isDirectory: true) }

    public func summarize(_ recording: Recording, progress: @escaping @Sendable (SummaryProgress) async -> Void) async throws -> SummaryProvenance {
        try requireReady()
        let claudeSource = ACPAgentPreset.preset(for: command.trimmingCharacters(in: .whitespacesAndNewlines))?.claudeSource
        do {
            return try await ACPSummaryAgent.run(recording, command: command, workingDirectory: workingDirectory,
                mcpExecutable: environment.mcpExecutable, storeDirectory: environment.dataDirectory, language: environment.language,
                imageTexts: await environment.noteImageTexts(recording), shellPath: await environment.agentShellPath(), model: model, progress: progress)
        } catch AgentSummaryFailure.authenticationRequired(let detail) where claudeSource != nil {
            throw AgentSummaryFailure.claudeSignInRequired(detail)
        } catch AgentSummaryFailure.exited(let detail) where detail.contains(ClaudeAgentAdapter.missingClaudeCodeMarker) {
            throw claudeSource == .code ? AgentSummaryFailure.claudeCodeMissing : AgentSummaryFailure.claudeDesktopCodeMissing
        }
    }
}
