import XCTest
@testable import HWYDCore

@MainActor final class AgentAccessTests: XCTestCase {
    private var root: URL!
    private var opened: [URL] = []

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("hwyd-agent-access-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        opened = []
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private var support: URL { root.appendingPathComponent("Claude") }
    /// A HWYD app with its bundle, at `/Applications` when `installed`, elsewhere otherwise.
    private func access(desktop: Bool = true, installed: Bool = true, withBundle: Bool = true) throws -> ClaudeDesktopAccess {
        let app = installed ? ClaudeDesktopAccess.installedApp : root.appendingPathComponent("How Was Your Day.app")
        let fixtureApp = root.appendingPathComponent("fixture.app")
        if withBundle {
            let resources = fixtureApp.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try Data("zip".utf8).write(to: resources.appendingPathComponent("hwyd.mcpb"))
        }
        // The location rule reads the app's path; the bundle file comes from the fixture.
        return ClaudeDesktopAccess(support: support, desktopInstalled: { desktop }, appBundle: app,
                                   bundle: withBundle ? fixtureApp.appendingPathComponent("Contents/Resources/hwyd.mcpb") : root.appendingPathComponent("missing.mcpb"), open: { self.opened.append($0) })
    }
    private func install(folder: String, name: String = "hwyd", author: String = "Antoine Lépée", enabled: Bool? = nil) throws {
        let directory = support.appendingPathComponent("Claude Extensions/\(folder)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["name": name, "author": ["name": author]]).write(to: directory.appendingPathComponent("manifest.json"))
        if let enabled {
            let settings = support.appendingPathComponent("Claude Extensions Settings")
            try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: ["isEnabled": enabled]).write(to: settings.appendingPathComponent("\(folder).json"))
        }
    }

    private func expect(_ access: ClaudeDesktopAccess, _ expected: AgentAccessState, line: UInt = #line) async {
        let state = await access.state()
        XCTAssertEqual(state, expected, line: line)
    }

    func testStatesFollowDesktopTheAppLocationAndTheInstalledManifest() async throws {
        try await expect(access(desktop: false), .agentMissing)
        try await expect(access(installed: false), .unsupportedLocation)
        try await expect(access(withBundle: false), .unsupportedLocation)
        try await expect(access(), .available)
        // Another extension, or one of another author, is not HWYD's.
        try install(folder: "local.mcpb.tolaria.tolaria", name: "tolaria", author: "Tolaria")
        try install(folder: "local.mcpb.someone.hwyd", author: "Someone")
        try await expect(access(), .available)
        // Found by its manifest, whatever id Desktop derived from the accented author name.
        try install(folder: "local.mcpb.antoine-lpe.hwyd")
        try await expect(access(), .granted)
        try install(folder: "local.mcpb.antoine-lpe.hwyd", enabled: false)
        try await expect(access(), .disabled)
        // Installed but HWYD moved away: what Desktop holds still decides.
        try await expect(access(installed: false), .disabled)
    }

    func testGrantOpensTheBundleOnlyWhenAvailable() async throws {
        let available = try access()
        try await available.grant()
        XCTAssertEqual(opened.map(\.lastPathComponent), ["hwyd.mcpb"])
        do { try await access(installed: false).grant(); XCTFail("granted from another location") } catch {}
        try install(folder: "local.mcpb.antoine-lpe.hwyd")
        do { try await access().grant(); XCTFail("granted twice") } catch {}
        XCTAssertEqual(opened.count, 1)
    }

    /// The identity searched for is the one scripts/make-mcpb.py packs.
    func testIdentityMatchesTheShippedManifest() throws {
        let manifest = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/MCPB/manifest.json").standardizedFileURL
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        XCTAssertEqual(object["name"] as? String, ClaudeDesktopAccess.manifestName)
        XCTAssertEqual((object["author"] as? [String: Any])?["name"] as? String, ClaudeDesktopAccess.manifestAuthor)
        let command = ((object["server"] as? [String: Any])?["mcp_config"] as? [String: Any])?["command"] as? String
        XCTAssertEqual(command, ClaudeDesktopAccess.installedApp.appendingPathComponent("Contents/Helpers/hwyd-mcp").path)
    }

    func testClientConfigurationNamesTheHelper() throws {
        let json = MCPClientConfiguration.json(helper: URL(fileURLWithPath: "/Applications/How Was Your Day.app/Contents/Helpers/hwyd-mcp"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: [String: String]]])
        XCTAssertEqual(object["mcpServers"]?["hwyd"]?["command"], "/Applications/How Was Your Day.app/Contents/Helpers/hwyd-mcp")
    }
}
