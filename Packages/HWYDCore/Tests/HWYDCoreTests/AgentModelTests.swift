import XCTest
@testable import HWYDCore

final class AgentModelTests: XCTestCase {
    /// Claude's adapter offers its models as a config option, its own default first.
    func testConfigOptionOfTheModelCategoryIsTheChoice() throws {
        let result: [String: Any] = ["sessionId": "s", "configOptions": [
            ["id": "mode", "category": "mode", "type": "select", "currentValue": "auto", "options": [["value": "auto", "name": "Auto"]]],
            ["id": "model", "category": "model", "type": "select", "currentValue": "opus", "options": [
                ["value": "default", "name": "Default (recommended)", "description": "Opus 5.5"],
                ["group": "latest", "name": "Latest", "options": [
                    ["value": "opus", "name": "Opus 5.5"], ["value": "sonnet", "name": "Sonnet 5.5", "description": "Most efficient"]]]]]]]
        let choice = try XCTUnwrap(ACPModelChoice.parse(result))
        XCTAssertEqual(choice.offer.models.map(\.id), ["default", "opus", "sonnet"], "Groups are flattened")
        XCTAssertEqual(choice.offer.current, "opus")
        let request = try XCTUnwrap(choice.request(selecting: "sonnet", session: "s"))
        XCTAssertEqual(request.method, "session/set_config_option")
        XCTAssertEqual(request.params as? [String: String], ["sessionId": "s", "configId": "model", "value": "sonnet"])
        XCTAssertNil(choice.request(selecting: "gpt", session: "s"), "A model the agent does not offer is never sent")
        XCTAssertEqual(choice.label(of: "sonnet"), "Sonnet 5.5")
        XCTAssertEqual(choice.label(of: "default"), "Opus 5.5", "The default entry is named by the model it stands for")
    }

    /// Codex's adapter still uses the earlier `models` field.
    func testEarlierModelsFieldIsTheChoiceWhenThereIsNoConfigOption() throws {
        let result: [String: Any] = ["sessionId": "s", "models": ["currentModelId": "a[high]", "availableModels": [
            ["modelId": "a[high]", "name": "A (high)"], ["modelId": "b[low]", "name": "B (low)"]]]]
        let choice = try XCTUnwrap(ACPModelChoice.parse(result))
        XCTAssertEqual(choice.offer, AgentModels(models: [AgentModel(id: "a[high]", name: "A (high)"), AgentModel(id: "b[low]", name: "B (low)")], current: "a[high]"))
        let request = try XCTUnwrap(choice.request(selecting: "b[low]", session: "s"))
        XCTAssertEqual(request.method, "session/set_model")
        XCTAssertEqual(request.params as? [String: String], ["sessionId": "s", "modelId": "b[low]"])
    }

    func testAgentWithoutModelChoiceOffersNone() {
        XCTAssertNil(ACPModelChoice.parse(["sessionId": "s"]))
        XCTAssertNil(ACPModelChoice.parse(["sessionId": "s", "configOptions": [["id": "mode", "category": "mode", "type": "select", "options": []]]]))
    }

    /// Over real pipes: the chosen model is selected in the session before the prompt, and the
    /// provenance names it.
    func testScriptedAgentWritesWithTheChosenModel() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("calls.txt")
        let item = AgentSummaryTests.recording()
        let script = try scriptedAgent(in: directory, log: log, for: item)
        let result = try await ACPSummaryAgent.run(item, command: "python3 " + script.path, workingDirectory: directory,
                                                   mcpExecutable: URL(fileURLWithPath: "/usr/bin/true"), storeDirectory: directory, model: "sonnet")
        XCTAssertEqual(result.model, "model-agent 1.0 · Sonnet 5.5")
        XCTAssertNil(result.unavailableModel)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "set model sonnet\nprompt\n", "The model is set before the prompt")
    }

    func testScriptedAgentKeepsItsDefaultWithoutChoice() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("calls.txt")
        let item = AgentSummaryTests.recording()
        let script = try scriptedAgent(in: directory, log: log, for: item)
        let result = try await ACPSummaryAgent.run(item, command: "python3 " + script.path, workingDirectory: directory,
                                                   mcpExecutable: URL(fileURLWithPath: "/usr/bin/true"), storeDirectory: directory)
        XCTAssertEqual(result.model, "model-agent 1.0 · Opus 5.5", "The provenance names the agent's own model")
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "prompt\n")
    }

    /// A model the agent no longer offers falls back on the agent's own default; the provenance
    /// records the model that could not be used, for the app to say so.
    func testModelNoLongerOfferedFallsBackOnTheAgentDefault() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("calls.txt")
        let item = AgentSummaryTests.recording()
        let script = try scriptedAgent(in: directory, log: log, for: item)
        let result = try await ACPSummaryAgent.run(item, command: "python3 " + script.path, workingDirectory: directory,
                                                   mcpExecutable: URL(fileURLWithPath: "/usr/bin/true"), storeDirectory: directory, model: "retired")
        XCTAssertEqual(result.model, "model-agent 1.0 · Opus 5.5", "Written with the agent's default")
        XCTAssertEqual(result.unavailableModel, "retired")
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "prompt\n", "A model the agent does not offer is never sent")
    }

    func testCatalogReadsTheModelsWithoutAPrompt() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = directory.appendingPathComponent("calls.txt")
        let script = try scriptedAgent(in: directory, log: log)
        let offer = try await ACPSummaryAgent.models(command: "python3 " + script.path, workingDirectory: directory, shellPath: nil)
        XCTAssertEqual(offer.models.map(\.id), ["opus", "sonnet"])
        XCTAssertEqual(offer.current, "opus")
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path), "No prompt and no model change")
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("acp-model-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// An agent offering Opus and Sonnet, that logs model changes and prompts, then submits a summary.
    private func scriptedAgent(in directory: URL, log: URL, for item: Recording = AgentSummaryTests.recording()) throws -> URL {
        let content = try AgentSummaryTask.accept(Data(AgentSummaryTests.valid.utf8), recording: item)
        let handoff = String(decoding: try JSONEncoder().encode(AgentSummaryTask.Handoff(inputHash: SummaryPipeline.inputHash(item), summary: content)), as: UTF8.self)
        let quoted = { (text: String) in String(decoding: try! JSONSerialization.data(withJSONObject: [text], options: [.fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self) + "[0]" }
        let script = directory.appendingPathComponent("agent.py")
        try """
        import json, sys, os
        HANDOFF = \(quoted(handoff))
        LOG = \(quoted(log.path))
        OPTIONS = [{"id": "model", "name": "Model", "category": "model", "type": "select", "currentValue": "opus",
                    "options": [{"value": "opus", "name": "Opus 5.5"}, {"value": "sonnet", "name": "Sonnet 5.5"}]}]
        def send(obj): sys.stdout.write(json.dumps(obj) + "\\n"); sys.stdout.flush()
        def note(text): open(LOG, "a").write(text + "\\n")
        handoff_dir = None
        for line in sys.stdin:
            msg = json.loads(line); m = msg.get("method")
            if m == "initialize": send({"jsonrpc": "2.0", "id": msg["id"], "result": {"protocolVersion": 1, "agentInfo": {"name": "model-agent", "version": "1.0"}}})
            elif m == "session/new":
                servers = msg["params"]["mcpServers"]
                if servers:
                    args = servers[0]["args"]; handoff_dir = args[args.index("--summary-handoff") + 1]
                send({"jsonrpc": "2.0", "id": msg["id"], "result": {"sessionId": "s1", "configOptions": OPTIONS}})
            elif m == "session/set_config_option":
                note("set " + msg["params"]["configId"] + " " + msg["params"]["value"])
                OPTIONS[0]["currentValue"] = msg["params"]["value"]
                send({"jsonrpc": "2.0", "id": msg["id"], "result": {"configOptions": OPTIONS}})
            elif m == "session/prompt":
                note("prompt")
                open(os.path.join(handoff_dir, "summary.json"), "w").write(HANDOFF)
                send({"jsonrpc": "2.0", "id": msg["id"], "result": {"stopReason": "end_turn"}})
        """.write(to: script, atomically: true, encoding: .utf8)
        return script
    }
}
