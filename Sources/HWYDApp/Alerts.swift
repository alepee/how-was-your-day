import Foundation
@preconcurrency import UserNotifications
import HWYDCore

/// Something HWYD asks or tells the user while they are in another app: the offer to record a
/// call, a meeting reminder, « Vous avez fini ? », a microphone offer, a notice. It says nothing of
/// how it shows: `AlertPresenter` decides, from the user's choice.
///
/// `answer` receives the identifier of the action chosen, `opened` for a click on the alert when it
/// has one, and `closed` when the user closes it or it expires, when it has one. A withdrawn alert
/// answers nothing.
struct UserAlert: Identifiable {
    struct Action: Identifiable, Equatable {
        let id: String
        let title: String
        var primary = false
    }
    let id: String
    /// This presentation of the alert: an answer given to an alert replaced since under the same
    /// `id` answers nothing.
    let token = UUID()
    var symbol = "waveform"
    let title: String
    let message: String
    var actions: [Action] = []
    var opened: String?
    var closed: String?
    /// Whether the frontmost HWYD already shows the question: a system notification then goes to the
    /// Notification Center only, without a banner.
    var shownInApp: (@MainActor () -> Bool)?
    /// The alert could not be shown (notifications refused or failed): what it stood for may be
    /// shown again later.
    var undelivered: (@MainActor () -> Void)?
    let answer: @MainActor (String) -> Void

    /// The action as logs show it: a meeting's identifier stays out of them.
    static func logged(_ action: String) -> String {
        action.hasPrefix("record-meeting.") ? "record-meeting" : action
    }
}

/// Shows and withdraws alerts. Every alert goes through the one the user chose, so that they all
/// show the same way: `AlertChannel` picks it.
@MainActor protocol AlertPresenter: AnyObject {
    /// Shows `alert`, replacing a shown alert with the same identifier.
    func show(_ alert: UserAlert)
    func withdraw(where condition: (String) -> Bool)
    /// Identifiers of the alerts shown and not answered yet.
    var shownIDs: Set<String> { get }
}
extension AlertPresenter {
    func withdraw(_ id: String) { withdraw { $0 == id } }
}

/// The alerts as macOS notifications: they follow Focus modes and stay in the Notification Center.
/// Each alert gets a category named after it, carrying its actions; an answer to a notification
/// replaced since answers nothing.
@MainActor final class NativeAlerts: AlertPresenter {
    private static let categoryPrefix = SystemNotifications.alertCategoryPrefix
    private let notifications: SystemNotifications
    /// The alert each posted notification answers, by the token it carries.
    private var posted: [String: UserAlert] = [:]
    private var tokens: [String: String] = [:]

    init(notifications: SystemNotifications) { self.notifications = notifications }

    var shownIDs: Set<String> { Set(tokens.keys) }

    func show(_ alert: UserAlert) {
        if let old = tokens[alert.id] { posted[old] = nil }
        let token = alert.token.uuidString
        posted[token] = alert; tokens[alert.id] = token
        let category = UNNotificationCategory(identifier: Self.categoryPrefix + alert.id,
                                              actions: alert.actions.map { UNNotificationAction(identifier: $0.id, title: $0.title, options: []) },
                                              intentIdentifiers: [], options: alert.closed == nil ? [] : [.customDismissAction])
        var presentation: SystemNotifications.Presentation?
        if let quiet = alert.shownInApp {
            presentation = { quiet() ? [.list] : [.banner, .sound, .list] }
        }
        notifications.register([category], presentation: presentation) { [weak self] action, userInfo in
            self?.answer(action, token: userInfo["alert"] as? String)
        }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.message
        content.categoryIdentifier = category.identifier
        content.userInfo = ["alert": token]
        notifications.post(alert.id, content) { [weak self] in
            // Refused or failed: nothing stands, and the feature may show it again later.
            guard let self, self.tokens[alert.id] == token else { return }
            self.forget(alert.id)
            alert.undelivered?()
        }
    }
    private func forget(_ id: String) {
        if let token = tokens.removeValue(forKey: id) { posted[token] = nil }
        notifications.unregister([Self.categoryPrefix + id])
    }

    func withdraw(where condition: (String) -> Bool) {
        let ids = tokens.keys.filter(condition)
        guard !ids.isEmpty else { return }
        for id in ids { if let token = tokens.removeValue(forKey: id) { posted[token] = nil } }
        notifications.withdraw(ids)
        notifications.unregister(ids.map { Self.categoryPrefix + $0 })
    }

    private func answer(_ action: String, token: String?) {
        // Only the notification still standing: an older one with the same identifier answers nothing.
        guard let token, let alert = posted[token] else { return }
        forget(alert.id)
        Diagnostics.alerts.info("answer \(UserAlert.logged(action), privacy: .public) to \(alert.id, privacy: .private) (notification)")
        switch action {
        case UNNotificationDefaultActionIdentifier: if let opened = alert.opened { alert.answer(opened) }
        case UNNotificationDismissActionIdentifier: if let closed = alert.closed { alert.answer(closed) }
        default: alert.answer(action)
        }
    }
}

/// The user's choice between macOS notifications and the floating alert, for every alert at once.
/// Switching moves the alerts still shown to the other presenter.
@MainActor final class AlertChannel: AlertPresenter {
    private let native: any AlertPresenter
    private let floating: any AlertPresenter
    private var alerts: [String: UserAlert] = [:]
    var usesFloating: Bool {
        didSet {
            guard usesFloating != oldValue else { return }
            let from = usesFloating ? native : floating
            let moving = from.shownIDs
            from.withdraw { moving.contains($0) }
            for id in moving { if let alert = alerts[id] { current.show(alert) } }
        }
    }
    private var current: any AlertPresenter { usesFloating ? floating : native }

    init(native: any AlertPresenter, floating: any AlertPresenter, usesFloating: Bool) {
        self.native = native; self.floating = floating; self.usesFloating = usesFloating
    }

    var shownIDs: Set<String> { current.shownIDs }

    func show(_ alert: UserAlert) {
        // Answered alerts are forgotten: only those still shown move when the choice changes.
        alerts = alerts.filter { current.shownIDs.contains($0.key) }
        alerts[alert.id] = alert
        current.show(alert)
    }
    func withdraw(where condition: (String) -> Bool) {
        alerts = alerts.filter { !condition($0.key) }
        native.withdraw(where: condition); floating.withdraw(where: condition)
    }
}
