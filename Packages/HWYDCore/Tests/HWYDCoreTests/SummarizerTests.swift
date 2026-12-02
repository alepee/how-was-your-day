import XCTest
@testable import HWYDCore

/// Availability of each summarizer and the factory's choice. No agent starts.
final class SummarizerTests: XCTestCase {
    private let environment = SummarizerEnvironment(
        dataDirectory: URL(fileURLWithPath: "/tmp/hwyd-summarizer-tests"),
        mcpExecutable: URL(fileURLWithPath: "/tmp/hwyd-mcp"))

    func testDisabledFeatureIsUnavailable() {
        let summarizer = SummarizerFactory.make(SummaryConfiguration(enabled: false), environment: environment)
        XCTAssertTrue(summarizer is UnavailableSummarizer)
        XCTAssertEqual(summarizer.availability, .unavailable(.disabled))
    }

    func testARemovedProviderSaysSoUntilTheSummaryIsTurnedOn() {
        let off = SummarizerFactory.make(SummaryConfiguration(enabled: false, providerRemoved: true), environment: environment)
        XCTAssertEqual(off.availability, .unavailable(.providerRemoved))
        XCTAssertEqual(off.disclosure.detail, SummaryUnavailability.providerRemoved.localizedDescription)
        let on = SummarizerFactory.make(SummaryConfiguration(enabled: true, providerRemoved: true), environment: environment)
        XCTAssertTrue(on is AgentSummarizer)
    }

    func testFactoryHandsAnEnabledSummaryToTheAgent() {
        let summarizer = SummarizerFactory.make(SummaryConfiguration(enabled: true, agentCommand: "codex-acp", agentDirectory: "~/Notes"), environment: environment)
        XCTAssertEqual((summarizer as? AgentSummarizer)?.command, "codex-acp")
        XCTAssertEqual((summarizer as? AgentSummarizer)?.directory, "~/Notes")
    }

    func testAgentNeedsACommand() {
        XCTAssertEqual(AgentSummarizer(command: "claude-agent-acp", directory: "~", environment: environment).availability, .ready)
        XCTAssertEqual(AgentSummarizer(command: "  ", directory: "~", environment: environment).availability, .unavailable(.agentCommandMissing))
        XCTAssertEqual(AgentSummarizer(command: "x", directory: "~/Notes", environment: environment).workingDirectory.path,
                       (NSHomeDirectory() as NSString).appendingPathComponent("Notes"))
    }

    func testReasonsReuseTheAgentMessages() {
        XCTAssertEqual(SummaryUnavailability.agentCommandMissing.localizedDescription, AgentSummaryFailure.commandMissing.localizedDescription)
        XCTAssertNil(SummaryAvailability.ready.reason)
        XCTAssertNotNil(SummaryAvailability.unavailable(.disabled).reason)
    }

    func testUnavailableSummarizersRefuseToRun() async {
        let recording = Recording(title: "Fixture", isDemo: true)
        let summarizers: [any Summarizer] = [
            UnavailableSummarizer(reason: .disabled),
            UnavailableSummarizer(reason: .providerRemoved),
            AgentSummarizer(command: "", directory: "~", environment: environment),
        ]
        for summarizer in summarizers {
            do {
                _ = try await summarizer.summarize(recording) { _ in }
                XCTFail("\(type(of: summarizer)) ran while unavailable")
            } catch let reason as SummaryUnavailability {
                XCTAssertEqual(summarizer.availability, .unavailable(reason))
            } catch { XCTFail("Unexpected error \(error)") }
        }
    }

    /// Each implementation states where the draft is written.
    func testEachSummarizerDisclosesWhereTheDraftIsWritten() {
        let agent = SummarizerFactory.make(SummaryConfiguration(enabled: true), environment: environment).disclosure
        XCTAssertEqual(agent.label, "Brouillon de votre agent, à relire")
        let off = SummarizerFactory.make(SummaryConfiguration(enabled: false), environment: environment).disclosure
        XCTAssertEqual(off.label, "Brouillon à relire")
        XCTAssertEqual(off.detail, SummaryUnavailability.disabled.localizedDescription)
    }
}
