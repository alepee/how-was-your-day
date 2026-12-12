import Foundation
import HWYDCore

/// Meeting reminders, shown the way the user chose (`AlertPresenter`), each once: « Rejoindre et enregistrer » and
/// « Enregistrer sans rejoindre » for an online meeting, « Enregistrer la réunion » for a room;
/// a click shows HWYD. A meeting cancelled or over takes its reminder away.
@MainActor final class CalendarReminders {
    static let prefix = "calendar.reminder."
    static let testID = "calendar.reminder-test"
    private enum Answer {
        static let open = "open", close = "close", record = "record", joinRecord = "join-record"
    }
    private let alerts: any AlertPresenter
    private let activate: @MainActor (_ id: String, _ join: Bool) -> Void
    private let open: @MainActor () -> Void
    /// Closed or expired reminders leave the center: this keeps them from coming back.
    private var shown: Set<String> = []

    init(alerts: any AlertPresenter, activate: @escaping @MainActor (String, Bool) -> Void, open: @escaping @MainActor () -> Void) {
        self.alerts = alerts; self.activate = activate; self.open = open
    }
    /// Shows the reminders due at `now` among `events`, `minutes` before each start.
    func update(_ events: [CalendarContext], minutes: Int, now: Date) {
        let ids = Set(events.map { Self.prefix + $0.id })
        shown.formIntersection(ids)
        alerts.withdraw { $0.hasPrefix(Self.prefix) && !ids.contains($0) }
        for event in MeetingRules.dueReminders(events, minutes: minutes, now: now) where shown.insert(Self.prefix + event.id).inserted {
            Diagnostics.alerts.info("reminder due for \(event.id, privacy: .private) starting \(event.start, privacy: .public)")
            let online = event.meetingURL != nil
            alerts.show(card(id: Self.prefix + event.id, title: String(localized: "Une réunion va commencer"),
                             message: String(localized: "« \(event.title) » à \(event.start.formatted(date: .omitted, time: .shortened))."),
                             actions: online
                                ? [.init(id: Answer.joinRecord, title: String(localized: "Rejoindre et enregistrer"), primary: true),
                                   .init(id: Answer.record, title: String(localized: "Enregistrer sans rejoindre"))]
                                : [.init(id: Answer.record, title: String(localized: "Enregistrer la réunion"), primary: true)],
                             meeting: event.id, undelivered: { [weak self] in self?.shown.remove(Self.prefix + event.id) }))
        }
    }
    /// `failed` runs when the reminder could not be shown (notifications refused).
    func showTest(failed: @escaping @MainActor () -> Void = {}) {
        alerts.show(card(id: Self.testID, title: String(localized: "HWYD · Rappel de test"),
                         message: String(localized: "Les rappels sont prêts. Ce test ne démarre aucun enregistrement."), actions: [], meeting: nil,
                         undelivered: failed))
    }
    /// Takes the reminders away; those already shown stay shown, so turning reminders back on does
    /// not bring them back.
    func hide() {
        alerts.withdraw { $0.hasPrefix(Self.prefix) || $0 == Self.testID }
    }
    func clear() {
        shown = []
        hide()
    }
    /// A reminder that could not be shown (`undelivered`) is shown again at the next refresh while it is due.
    private func card(id: String, title: String, message: String, actions: [UserAlert.Action], meeting: String?,
                      undelivered: (@MainActor () -> Void)? = nil) -> UserAlert {
        UserAlert(id: id, symbol: "calendar", title: title, message: message, actions: actions, opened: Answer.open, closed: Answer.close,
                  undelivered: undelivered) { [weak self] action in
            switch action {
            case Answer.joinRecord, Answer.record: if let meeting { self?.activate(meeting, action == Answer.joinRecord) }
            case Answer.open: self?.open()
            default: break
            }
        }
    }
}
