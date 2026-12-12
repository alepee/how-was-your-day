import Combine
import Foundation
import HWYDCore

/// The proposal to record a call another application seems to hold, shown the way the user chose
/// (`AlertPresenter`): the user is in that application, not in HWYD. It offers each calendar meeting under way, then
/// « Sans événement », or « Enregistrer » when none is; « Pas cette fois » and « Ignorer cette app »
/// follow. A click on the card asks in HWYD which meeting to record, or records and shows the
/// capture without one. Closing it declines; a floating alert left unanswered declines too once it
/// leaves, so that another application can be proposed. Nothing is recorded without an answer.
@MainActor final class ConversationAlerts {
    static let alertID = "conversation.proposal"
    private let alerts: any AlertPresenter
    private var shown: ConversationProposal?
    /// The meetings under way when the shown proposal appeared, offered as its buttons.
    private var meetings: [CalendarContext] = []
    private var changes: AnyCancellable?
    private weak var detector: ConversationDetector?
    private var underWay: @MainActor () -> [CalendarContext] = { [] }
    private var record: @MainActor (CalendarContext?, Bool) -> Void = { _, _ in }
    private var choose: @MainActor ([CalendarContext]) -> Void = { _ in }
    private var ignore: @MainActor (ConversationApp) -> Void = { _ in }

    init(alerts: any AlertPresenter) { self.alerts = alerts }

    /// Follows the proposals of `detector`. `meetings` gives the calendar's meetings under way;
    /// `record` starts the capture the user accepted, of one of them or of none, and reveals it when
    /// the card was clicked; `choose` asks in HWYD which meeting to record; `ignore` never proposes
    /// the application again.
    func follow(_ detector: ConversationDetector, meetings: @escaping @MainActor () -> [CalendarContext],
                record: @escaping @MainActor (CalendarContext?, _ reveal: Bool) -> Void,
                choose: @escaping @MainActor ([CalendarContext]) -> Void,
                ignore: @escaping @MainActor (ConversationApp) -> Void) {
        self.detector = detector; underWay = meetings
        self.record = record; self.choose = choose; self.ignore = ignore
        changes = detector.$proposal.sink { [weak self] proposal in
            MainActor.assumeIsolated { self?.show(proposal) }
        }
    }
    /// Answers `proposal`, only while it is still pending.
    func answer(_ action: String, proposal id: UUID) {
        guard let detector, let pending = detector.proposal, pending.id == id else { return }
        switch ConversationAnswer(action: action, shown: meetings, underWay: action == ConversationAnswer.click ? underWay() : []) {
        case .record(let meeting, let reveal): detector.answer(); record(meeting, reveal)
        case .choose(let meetings): detector.answer(); choose(meetings)
        case .decline: detector.answer()
        case .ignore: ignore(pending.app)
        case .none: break
        }
    }
    private func show(_ proposal: ConversationProposal?) {
        guard proposal != shown else { return }
        shown = proposal
        guard let proposal else { meetings = []; alerts.withdraw(Self.alertID); return }
        meetings = underWay()
        alerts.show(Self.alert(proposal.app, meetings: meetings) { [weak self] in self?.answer($0, proposal: proposal.id) })
    }
    /// The card proposing to record the conversation `app` holds while `meetings` are under way.
    static func alert(_ app: ConversationApp, meetings: [CalendarContext], answer: @escaping @MainActor (String) -> Void) -> UserAlert {
        let recordActions = meetings.isEmpty
            ? [UserAlert.Action(id: ConversationAnswer.recordWithoutMeeting, title: String(localized: "conversation.record", defaultValue: "Enregistrer", comment: "Records the conversation another app holds"), primary: true)]
            : ConversationAnswer.offered(meetings).map { meeting in
                UserAlert.Action(id: ConversationAnswer.recordAction(meeting), title: String(localized: "Enregistrer « \(meeting.title) »"), primary: true)
            } + [UserAlert.Action(id: ConversationAnswer.recordWithoutMeeting, title: String(localized: "Sans événement"))]
        return UserAlert(id: alertID, title: String(localized: "Une conversation semble en cours"),
                             message: String(localized: "\(app.name) utilise le micro."),
                             actions: recordActions + [
                                UserAlert.Action(id: ConversationAnswer.declineAction, title: String(localized: "Pas cette fois")),
                                UserAlert.Action(id: ConversationAnswer.ignoreAction, title: String(localized: "Ignorer cette app"))
                             ], opened: ConversationAnswer.click, closed: ConversationAnswer.dismiss, answer: answer)
    }
}
