import CryptoKit
import Foundation

/// The Claude Code that Claude Desktop downloads for its own sessions. A Mac with Claude Desktop
/// but without the `claude` command line tool can still run Claude as a summary agent: HWYD's copy
/// of the ACP adapter (`ClaudeAgentAdapter`) starts this executable.
///
/// Desktop keeps it in `~/Library/Application Support/Claude/claude-code/<version>/<hash>/claude.app`,
/// with a `.verified` marker once the download is checked. The path changes with each Desktop
/// update, so it is looked up at each use and never stored.
public enum ClaudeDesktopCode {
    /// The adapter sends a session's MCP servers and settings over stdin, which needs this version.
    public static let minimumVersion = [2, 1, 328]

    public static func root(home: String) -> URL {
        URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Library/Application Support/Claude/claude-code", isDirectory: true)
    }

    /// The newest verified executable recent enough, if Claude Desktop has downloaded one.
    public static func executable(home: String = NSHomeDirectory(), fileManager: FileManager = .default) -> URL? {
        executable(in: root(home: home), fileManager: fileManager)
    }

    static func executable(in root: URL, fileManager: FileManager = .default) -> URL? {
        let versions = ((try? fileManager.contentsOfDirectory(atPath: root.path)) ?? [])
            .compactMap { name in version(name).map { (name, $0) } }
            .filter { !$0.1.lexicographicallyPrecedes(minimumVersion) }
            .sorted { $1.1.lexicographicallyPrecedes($0.1) }
        for (name, _) in versions {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            let builds = ((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
            for build in builds {
                let base = directory.appendingPathComponent(build, isDirectory: true)
                let executable = base.appendingPathComponent("claude.app/Contents/MacOS/claude")
                if fileManager.fileExists(atPath: base.appendingPathComponent(".verified").path),
                   fileManager.isExecutableFile(atPath: executable.path) { return executable }
            }
        }
        return nil
    }

    /// `2.1.334` as `[2, 1, 334]`; nil for any other name.
    static func version(_ name: String) -> [Int]? {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        return parts.compactMap { $0 }
    }
}

enum ClaudeSource: Equatable, Sendable {
    case automatic, code, desktop

    var lookup: String {
        switch self {
        case .automatic: ClaudeAgentAdapter.claudeCodeLookup
        case .code: "cli=\"$(command -v claude)\""
        case .desktop: "cli=\"$\(ClaudeAgentAdapter.claudeCodeVariable)\""
        }
    }

    var requireExecutable: String {
        lookup + "; if [ ! -x \"$cli\" ]; then echo \(ClaudeAgentAdapter.missingClaudeCodeMarker) >&2; exit 127; fi"
    }
}

/// HWYD's copy of the standalone Claude ACP adapter (`claude-agent-acp`, no Node.js needed).
/// An adapter the user installed with npm comes first on the search path.
///
/// The adapter is a pinned release whose archive is checked against its SHA-256 before use. It is
/// kept in `~/Library/Application Support/HWYD/Agents`, and a wrapper named `claude-agent-acp` in
/// its `bin` directory keeps the old automatic behavior for the legacy command.
public enum ClaudeAgentAdapter {
    public static let version = "0.114.0"
    /// The environment variable through which HWYD names the Claude Code to run (`AgentSearchPath.environment`).
    public static let claudeCodeVariable = "HWYD_CLAUDE_CODE"

    public struct Archive: Equatable, Sendable {
        public let url: URL
        public let sha256: String
    }
    /// The release archive for this Mac's architecture.
    public static var archive: Archive {
        #if arch(arm64)
        archive(architecture: "arm64")!
        #else
        archive(architecture: "x64")!
        #endif
    }
    static func archive(architecture: String) -> Archive? {
        let digests = ["arm64": "d4067e15c865a7a1fdd0025bfd1623201378b7eae678402e2393c5a6a11aa508",
                       "x64": "8c31a27c7f9a1784b557dbee3bccdd5c38727c58e94cebe95bda0b5b195c61b9"]
        guard let digest = digests[architecture] else { return nil }
        let name = "claude-agent-acp-darwin-\(architecture).zip"
        return Archive(url: URL(string: "https://github.com/agentclientprotocol/claude-agent-acp/releases/download/v\(version)/\(name)")!, sha256: digest)
    }

    public static func directory(home: String) -> URL {
        URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Library/Application Support/HWYD/Agents", isDirectory: true)
    }
    /// On the agents' search path, after the user's own directories: an adapter the user installed wins.
    public static func binDirectory(home: String) -> URL { directory(home: home).appendingPathComponent("bin", isDirectory: true) }
    static func executable(home: String) -> URL { directory(home: home).appendingPathComponent("\(version)/claude-agent-acp") }
    static func wrapper(home: String) -> URL { binDirectory(home: home).appendingPathComponent("claude-agent-acp") }

    /// What the wrapper prints on stderr when no Claude Code is found; the app words it (`AgentSummaryFailure.claudeCodeMissing`).
    public static let missingClaudeCodeMarker = "HWYD_CLAUDE_CODE_MISSING"

    /// Honor adapters on the user's PATH. Bypass HWYD's old wrapper, which always selected a CLI
    /// automatically, and launch the installed adapter directly when that wrapper is found.
    private static let adapterLookup = """
        adapter="$(command -v claude-agent-acp)"
        if [ ! -x "$adapter" ] || [ "$adapter" -ef "$HWYD_CLAUDE_ADAPTER_WRAPPER" ]; then
            adapter="$HWYD_CLAUDE_ADAPTER"
        fi
        """

    static func launchScript(for source: ClaudeSource) -> String {
        """
        \(source.requireExecutable)
        \(adapterLookup)
        export CLAUDE_CODE_EXECUTABLE="$cli"
        if [ ! -x "$adapter" ]; then echo 'claude-agent-acp: command not found' >&2; exit 127; fi
        exec "$adapter"
        """
    }

    static let externalAdapterMarker = "hwyd-external-claude-adapter"
    static let legacyWrapperMarker = "hwyd-legacy-claude-wrapper"

    /// The legacy launch used a login shell and passed no CLI override to third-party adapters.
    static var legacyAdapterDetectionScript: String {
        """
        adapter="$(command -v claude-agent-acp)"
        if [ -x "$adapter" ]; then
            if [ "$adapter" -ef "$HWYD_CLAUDE_ADAPTER_WRAPPER" ]; then
                echo \(legacyWrapperMarker)
            else
                echo \(externalAdapterMarker)
            fi
        fi
        """
    }

    /// Detect the two sources independently, without starting either executable.
    public static var detectionScript: String {
        """
        \(adapterLookup)
        if [ -x "$adapter" ]; then echo claude-agent-acp; fi
        \(ClaudeSource.code.lookup)
        if [ -x "$cli" ]; then echo claude; fi
        \(ClaudeSource.desktop.lookup)
        if [ -x "$cli" ]; then echo \(ACPAgentPreset.claudeDesktop.cli); fi
        """
    }

    /// Shell lines that set `cli` to the Claude Code to run: the user's `claude` command when it is
    /// recent enough for the adapter (`ClaudeDesktopCode.minimumVersion`), else the one HWYD names,
    /// else an older `claude` all the same, whose error then says it is too old.
    static var claudeCodeLookup: String {
        let (major, minor, patch) = (ClaudeDesktopCode.minimumVersion[0], ClaudeDesktopCode.minimumVersion[1], ClaudeDesktopCode.minimumVersion[2])
        return "cli=\"\"; own=\"$(command -v claude)\"; "
            + "if [ -n \"$own\" ] && \"$own\" --version 2>/dev/null | awk -F'[. ]' "
            + "'{ exit !(($1>\(major))||($1==\(major)&&$2>\(minor))||($1==\(major)&&$2==\(minor)&&$3>=\(patch))) } END { if (NR == 0) exit 1 }'; then cli=\"$own\"; fi; "
            + "cli=\"${cli:-$\(claudeCodeVariable)}\"; cli=\"${cli:-$own}\""
    }

    /// The `claude-agent-acp` HWYD puts on the search path: it names the Claude Code, then starts the adapter.
    static func wrapperScript(adapter: URL) -> String {
        """
        #!/bin/sh
        # Written by How Was Your Day: starts its copy of the Claude ACP adapter.
        \(claudeCodeLookup)
        if [ -z "$cli" ]; then
          echo "\(missingClaudeCodeMarker)" >&2
          exit 127
        fi
        export CLAUDE_CODE_EXECUTABLE="$cli"
        exec '\(adapter.path.replacingOccurrences(of: "'", with: "'\\''"))' "$@"
        """ + "\n"
    }

    public enum InstallFailure: Error, Equatable {
        case checksumMismatch
        case extractionFailed(String)
    }

    /// Checks the downloaded archive, extracts the adapter (the archive's copy of the Claude CLI is
    /// left out), then writes the wrapper. Earlier versions are removed.
    public static func install(archive file: URL, expectedSHA256: String, home: String = NSHomeDirectory()) throws {
        guard try sha256(of: file) == expectedSHA256 else { throw InstallFailure.checksumMismatch }
        let fileManager = FileManager.default
        let root = directory(home: home)
        let staging = root.appendingPathComponent(".staging-" + UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", file.path, staging.path]
        unzip.standardOutput = FileHandle.nullDevice; unzip.standardError = FileHandle.nullDevice
        do { try unzip.run() } catch { throw InstallFailure.extractionFailed(error.localizedDescription) }
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { throw InstallFailure.extractionFailed("ditto \(unzip.terminationStatus)") }
        guard let extracted = fileManager.enumerator(at: staging, includingPropertiesForKeys: nil)?
            .compactMap({ $0 as? URL }).first(where: { $0.lastPathComponent == "claude-agent-acp" }) else {
            throw InstallFailure.extractionFailed("claude-agent-acp")
        }
        let versionDirectory = root.appendingPathComponent(version, isDirectory: true)
        let adapter = executable(home: home)
        try? fileManager.removeItem(at: versionDirectory)
        try fileManager.createDirectory(at: versionDirectory, withIntermediateDirectories: true)
        try fileManager.moveItem(at: extracted, to: adapter)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adapter.path)

        let bin = binDirectory(home: home)
        try fileManager.createDirectory(at: bin, withIntermediateDirectories: true)
        let wrapper = wrapper(home: home)
        try Data(wrapperScript(adapter: adapter).utf8).write(to: wrapper, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)

        for name in (try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []
        where ClaudeDesktopCode.version(name) != nil && name != version {
            try? fileManager.removeItem(at: root.appendingPathComponent(name, isDirectory: true))
        }
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Signing Claude in for summaries: Claude Desktop's own sign-in is not shared with the Claude Code
/// HWYD starts, so the user signs in once, in the browser, with the same claude.ai account.
public enum ClaudeSignIn {
    /// Exit status of the scripts, and of the adapter wrapper, when no Claude Code is found.
    public static let missingStatus: Int32 = 127
    /// Prints the sign-in state as JSON (`loggedIn`).
    public static var statusScript: String { statusScript(for: .claude) }
    public static func statusScript(for preset: ACPAgentPreset) -> String { script("auth status", for: preset) }
    /// Opens the browser and waits until the user has signed in with their Claude subscription.
    public static var signInScript: String { signInScript(for: .claude) }
    public static func signInScript(for preset: ACPAgentPreset) -> String { script("auth login --claudeai", for: preset) }
    static func script(_ arguments: String, for preset: ACPAgentPreset) -> String {
        (preset.claudeSource ?? .automatic).requireExecutable + "; exec \"$cli\" \(arguments)"
    }
    /// Whether `auth status` says Claude is signed in; nil when its output cannot be read.
    public static func isSignedIn(statusOutput: String) -> Bool? {
        guard let start = statusOutput.firstIndex(of: "{"), let end = statusOutput.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(statusOutput[start...end].utf8)) as? [String: Any] else { return nil }
        return object["loggedIn"] as? Bool
    }
}
