import Foundation
import HWYDCore

/// Looks for the known ACP agents through a login shell, on the `PATH` the agent itself will be
/// launched with, and installs a missing adapter with the user's npm. Without the `claude` command,
/// Claude's adapter is downloaded instead when Claude Desktop has its own Claude Code (`ClaudeAgentAdapter`).
struct LoginShellAgentDiscovery: AgentDiscovery {
    var shellPath: UserShellPath = .shared
    /// How long HWYD waits for the user to sign in, in the browser.
    var signInTimeout: Duration = .seconds(10 * 60)

    func inventory() async -> AgentInventory {
        ACPAgentPreset.inventory(fromDetectionOutput: await run(ACPAgentPreset.detectionScript).output,
                                 claudeDesktopCode: ClaudeDesktopCode.executable() != nil)
    }
    func installAdapter(for preset: ACPAgentPreset) async throws {
        if preset == .claude, ClaudeDesktopCode.executable() != nil, await run("command -v claude >/dev/null 2>&1").status != 0 {
            return try await installClaudeAdapter()
        }
        guard let script = preset.adapterInstallScript, let command = preset.adapterInstallCommand else { return }
        switch await run(script).status {
        case 0: return
        case ACPAgentPreset.npmMissingStatus:
            throw AgentInstallFailure(message: String(localized: "L’adaptateur \(preset.name) s’installe avec npm, introuvable sur ce Mac. Installez Node.js (nodejs.org ou « brew install node »), puis réessayez."))
        default:
            throw AgentInstallFailure(message: String(localized: "Installation de l’adaptateur \(preset.name) impossible. Lancez dans un terminal : \(command)"))
        }
    }
    /// Downloads the pinned standalone adapter, checks it, and puts it on the agents' search path.
    private func installClaudeAdapter() async throws {
        let archive = ClaudeAgentAdapter.archive
        let file: URL
        do {
            let (downloaded, response) = try await URLSession.shared.download(from: archive.url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            file = downloaded
        } catch {
            throw AgentInstallFailure(message: String(localized: "Téléchargement de l’adaptateur Claude impossible. Vérifiez la connexion à internet, puis réessayez."))
        }
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try await Task.detached(priority: .utility) {
                try ClaudeAgentAdapter.install(archive: file, expectedSHA256: archive.sha256)
            }.value
        } catch ClaudeAgentAdapter.InstallFailure.checksumMismatch {
            throw AgentInstallFailure(message: String(localized: "L’adaptateur Claude téléchargé n’est pas celui attendu. Réessayez plus tard."))
        } catch {
            throw AgentInstallFailure(message: String(localized: "Installation de l’adaptateur Claude impossible : \(error.localizedDescription)"))
        }
        // An earlier directory may hold another `claude-agent-acp` that does not start.
        guard await run("command -v claude-agent-acp >/dev/null 2>&1").status == 0 else {
            throw AgentInstallFailure(message: String(localized: "L’adaptateur Claude est installé mais reste introuvable. Quittez puis rouvrez HWYD, et réessayez."))
        }
    }

    /// Only Claude asks: its sign-in is HWYD's to offer, while Claude Desktop's is not shared.
    func needsSignIn(for preset: ACPAgentPreset) async -> Bool {
        guard preset == .claude else { return false }
        let result = await run(ClaudeSignIn.statusScript, loginShell: false)
        guard result.status != ClaudeSignIn.missingStatus else { return false }
        return ClaudeSignIn.isSignedIn(statusOutput: result.output) == false
    }
    func signIn(for preset: ACPAgentPreset) async throws {
        guard preset == .claude else { return }
        let status = await run(ClaudeSignIn.signInScript, loginShell: false, timeout: signInTimeout).status
        try Task.checkCancellation()
        guard status == 0, await !needsSignIn(for: preset) else {
            throw AgentInstallFailure(message: String(localized: "Connexion à Claude non terminée. Réessayez, puis validez la connexion dans le navigateur."))
        }
    }

    /// Runs a script, in a login shell unless `loginShell` is false (the merged search path is set
    /// either way, and a login shell's startup files may print to the output). Stopped after
    /// `timeout` when one is given, and when the calling task is cancelled.
    private func run(_ script: String, loginShell: Bool = true, timeout: Duration? = nil) async -> (output: String, status: Int32) {
        let environment = AgentSearchPath.environment(shellPath: await shellPath.value())
        let running = RunningScript()
        return await withTaskCancellationHandler {
            await Task.detached(priority: .utility) {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: loginShell ? "/bin/zsh" : "/bin/sh")
                process.arguments = [loginShell ? "-lc" : "-c", script]
                process.environment = environment
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
                guard running.start(process) else { return ("", -1) }
                let watchdog = timeout.map { timeout in
                    Task { do { try await Task.sleep(for: timeout) } catch { return }; running.stop() }
                }
                let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                watchdog?.cancel()
                return (output, process.terminationStatus)
            }.value
        } onCancel: { running.stop() }
    }
}

/// The process of one script, stopped from another task: on cancellation or timeout.
private final class RunningScript: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var stopped = false
    /// Starts the process unless it was stopped already. False when it does not run.
    func start(_ process: Process) -> Bool {
        lock.withLock {
            guard !stopped, (try? process.run()) != nil else { return false }
            self.process = process
            return true
        }
    }
    func stop() {
        lock.withLock {
            stopped = true
            if let process, process.isRunning { process.terminate() }
        }
    }
}

struct AgentInstallFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
