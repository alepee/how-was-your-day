import Combine
import Foundation
@preconcurrency import UserNotifications
import HWYDCore

/// The proposal to record a conversation another application seems to hold, as a system
/// notification: the user is in that application, not in HWYD. It carries « Enregistrer »,
/// « Pas cette fois » and « Ignorer cette app »; clicking it records and shows the capture, since
/// the system brings HWYD forward then; dismissing it declines, and not answering leaves it until
/// the conversation is over. Nothing is recorded without one of these answers.
@MainActor final class ConversationAlerts {
    static let proposalID = "hwyd.conversation.proposal"
    private static let category = "conversation-proposal"
    private let notifications: SystemNotifications
    private var shown: ConversationProposal?
    private var changes: AnyCancellable?

    init(notifications: SystemNotifications) { self.notifications = notifications }

    /// Follows the proposals of `detector`; `record` starts the capture the user accepted, and
    /// reveals it when the answer brought HWYD forward; `ignore` never proposes the application again.
    func follow(_ detector: ConversationDetector, record: @escaping @MainActor (_ reveal: Bool) -> Void,
                ignore: @escaping @MainActor (ConversationApp) -> Void) {
        guard notifications.allowed else { return }
        let category = UNNotificationCategory(identifier: Self.category, actions: [
            UNNotificationAction(identifier: "record", title: String(localized: "conversation.record", defaultValue: "Enregistrer", comment: "Records the conversation another app holds"), options: []),
            UNNotificationAction(identifier: "decline", title: String(localized: "Pas cette fois"), options: []),
            UNNotificationAction(identifier: "ignore", title: String(localized: "Ignorer cette app"), options: [])
        ], intentIdentifiers: [], options: [.customDismissAction])
        notifications.register([category]) { [weak self, weak detector] action, userInfo in
            guard let self, let detector else { return }
            // Only the proposal still pending: an older notification answers nothing and goes away.
            guard let pending = detector.proposal, pending.id.uuidString == userInfo["proposal"] as? String else {
                if detector.proposal == nil { notifications.withdraw([Self.proposalID]) }
                return
            }
            switch action {
            case "record", UNNotificationDefaultActionIdentifier: detector.answer(); record(action != "record")
            case "decline", UNNotificationDismissActionIdentifier: detector.answer()
            case "ignore": ignore(pending.app)
            default: break
            }
        }
        changes = detector.$proposal.sink { [weak self] proposal in
            MainActor.assumeIsolated { self?.show(proposal) }
        }
    }
    /// A proposal left by an earlier launch answers nothing: it goes away once this instance
    /// answers notifications.
    func withdrawEarlierProposal() {
        notifications.withdraw([Self.proposalID])
    }
    private func show(_ proposal: ConversationProposal?) {
        guard proposal != shown else { return }
        shown = proposal
        guard let proposal else { notifications.withdraw([Self.proposalID]); return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Une conversation semble en cours")
        content.body = String(localized: "\(proposal.app.name) utilise le micro. Cliquez pour l’enregistrer avec HWYD.")
        content.categoryIdentifier = Self.category
        content.userInfo = ["proposal": proposal.id.uuidString]
        notifications.post(Self.proposalID, content)
    }
}
