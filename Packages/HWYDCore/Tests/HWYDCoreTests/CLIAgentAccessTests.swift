import XCTest
@testable import HWYDCore

/// A command line tool that answers from a script and records what it was asked.
private final class FakeCommands: AgentCommands, @unchecked Sendable {
    var installed: Set<String> = ["claude", "codex", "gemini"]
    var calls: [[String]] = []
    var answer: ([String]) -> (Int32, String) = { _ in (0, "") }
    func locate(_ name: String) async -> URL? { installed.contains(name) ? URL(fileURLWithPath: "/usr/local/bin/\(name)") : nil }
    func run(_ executable: URL, _ arguments: [String]) async throws -> (status: Int32, output: String) {
        calls.append([executable.lastPathComponent] + arguments)
        let (status, output) = answer(arguments); return (status, output)
    }
}

@MainActor final class CLIAgentAccessTests: XCTestCase {
    private var home: URL!
    private var helper: URL!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hwyd-cli-access-\(UUID())")
        helper = home.appendingPathComponent("How Was Your Day.app/Contents/Helpers/hwyd-mcp")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: helper.path, contents: Data(), attributes: [.posixPermissions: 0o755])
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    private func writeClaude(_ entry: [String: Any]?) throws {
        var object: [String: Any] = ["projects": [:]]
        if let entry { object["mcpServers"] = ["hwyd": entry, "other": ["command": "x"]] }
        try JSONSerialization.data(withJSONObject: object).write(to: home.appendingPathComponent(".claude.json"))
    }

    func testClaudeCodeStatesComeFromItsUserConfiguration() async throws {
        let commands = FakeCommands()
        let access = CLIAgentAccess(.claudeCode, commands: commands, helper: helper, home: home)
        var state = await access.state(); XCTAssertEqual(state, .available)
        try writeClaude(["type": "stdio", "command": helper.path, "args": ["--read-only"]])
        state = await access.state(); XCTAssertEqual(state, .outdated)
        try writeClaude(["type": "stdio", "command": "/elsewhere/hwyd-mcp", "args": []])
        state = await access.state(); XCTAssertEqual(state, .outdated)
        try writeClaude(["type": "stdio", "command": helper.path, "args": [], "env": [:]])
        state = await access.state(); XCTAssertEqual(state, .granted)
        commands.installed = []
        state = await access.state(); XCTAssertEqual(state, .agentMissing)
        XCTAssertTrue(commands.calls.isEmpty, "Claude Code's state is read from its file, without running it")
    }

    func testRepairRemovesThenAddsWithTheAgentsOwnTool() async throws {
        let commands = FakeCommands()
        try writeClaude(["command": helper.path, "args": ["--read-only"]])
        try await CLIAgentAccess(.claudeCode, commands: commands, helper: helper, home: home).grant()
        XCTAssertEqual(commands.calls, [["claude", "mcp", "remove", "--scope", "user", "hwyd"],
                                        ["claude", "mcp", "add", "--scope", "user", "hwyd", "--", helper.path]])
    }

    func testCodexReportsItsEntryAndAFailureIsExplained() async throws {
        let commands = FakeCommands()
        let access = CLIAgentAccess(.codex, commands: commands, helper: helper, home: home)
        commands.answer = { _ in (1, "Error: No MCP server named 'hwyd' found.") }
        var state = await access.state(); XCTAssertEqual(state, .available)
        let entry = { (args: [String], enabled: Bool) in
            String(decoding: try! JSONSerialization.data(withJSONObject: ["name": "hwyd", "enabled": enabled, "transport": ["type": "stdio", "command": self.helper.path, "args": args]]), as: UTF8.self)
        }
        commands.answer = { _ in (0, entry(["--read-only"], true)) }
        state = await access.state(); XCTAssertEqual(state, .outdated)
        commands.answer = { _ in (0, entry([], false)) }
        state = await access.state(); XCTAssertEqual(state, .disabled)
        commands.answer = { _ in (0, entry([], true)) }
        state = await access.state(); XCTAssertEqual(state, .granted)

        commands.calls = []
        commands.answer = { arguments in arguments.contains("get") ? (1, "not found") : (2, "warning\nError: config is read-only") }
        do { try await access.grant(); XCTFail("A refused configuration passed") }
        catch { XCTAssertTrue(error.localizedDescription.hasSuffix("Error: config is read-only"), error.localizedDescription) }
        XCTAssertEqual(commands.calls.last, ["codex", "mcp", "add", "hwyd", "--", helper.path])
    }

    func testGeminiAndAHelperThatCannotRun() async throws {
        let commands = FakeCommands()
        let gemini = CLIAgentAccess(.geminiCLI, commands: commands, helper: helper, home: home)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".gemini"), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["mcpServers": ["hwyd": ["command": helper.path]]]).write(to: home.appendingPathComponent(".gemini/settings.json"))
        var state = await gemini.state(); XCTAssertEqual(state, .granted)
        // A translocated or missing app cannot be given: its path would not last.
        let moved = CLIAgentAccess(.codex, commands: commands, helper: home.appendingPathComponent("missing/hwyd-mcp"), home: home)
        commands.answer = { _ in (1, "") }
        state = await moved.state(); XCTAssertEqual(state, .unsupportedLocation)
        do { try await moved.grant(); XCTFail("A missing helper was configured") } catch {}
    }
}
