import Combine
import Foundation
import HWYDCore

/// « Vous avez fini ? »: a forgotten capture runs while the user is in another app, or away, or
/// the call it records seems over. It carries « Pas encore » and « Arrêter »; not answering lets the
/// countdown stop the capture, then a notice says so. Speech or the call coming back, or an answer
/// in the app, withdraws it. It shows the way the user chose (`AlertPresenter`); while the capture
/// screen or the notepad shows the question in the frontmost HWYD, a notification only goes to the
/// Notification Center, without a banner.
@MainActor final class InactivityAlerts {
    static let promptID = "hwyd.inactivity.prompt"
    static let stoppedID = "hwyd.inactivity.stopped"
    private let alerts: any AlertPresenter
    private var shown: InactivityPrompt?
    private var changes: AnyCancellable?
    /// Whether the frontmost HWYD shows the question (capture screen or notepad).
    var isShownInApp: @MainActor () -> Bool = { false }

    init(alerts: any AlertPresenter) { self.alerts = alerts }

    /// Follows the questions of `capture`; answers go back to it.
    func follow(_ capture: CaptureSession, open: @escaping @MainActor () -> Void) {
        changes = capture.$inactivity.sink { [weak self, weak capture] prompt in
            MainActor.assumeIsolated {
                guard let self, let capture else { return }
                self.show(prompt, answeredBy: capture, open: open)
            }
        }
    }
    private func show(_ prompt: InactivityPrompt?, answeredBy capture: CaptureSession, open: @escaping @MainActor () -> Void) {
        guard prompt != shown else { return }
        shown = prompt
        guard let prompt else { alerts.withdraw(Self.promptID); return }
        alerts.show(UserAlert(id: Self.promptID, symbol: "stop.circle", title: String(localized: "Vous avez fini ?"), message: InactivityText.prompt(prompt),
                              actions: [.init(id: "keep", title: String(localized: "Pas encore"), primary: true),
                                        .init(id: "stop", title: String(localized: "Arrêter"))],
                              opened: "open", shownInApp: { [weak self] in self?.isShownInApp() == true }) { [weak capture] action in
            // Only the question still pending: an older alert answers nothing.
            guard let capture, capture.inactivity?.id == prompt.id else { return }
            switch action {
            case "keep": capture.keepRecording()
            case "stop": Task { await capture.stop() }
            case "open": open()
            default: break
            }
        })
    }
    /// The capture stopped on its own: says so, in place of the question.
    func stopped(_ reason: String) {
        alerts.withdraw(Self.promptID)
        alerts.show(UserAlert(id: Self.stoppedID, symbol: "stop.circle", title: String(localized: "Enregistrement arrêté"), message: reason) { _ in })
    }
}

/// What the capture screen and the notifications say about a capture in which nobody speaks, or
/// whose call seems over.
enum InactivityText {
    static func minutes(_ seconds: TimeInterval) -> Int { max(1, Int((seconds / 60).rounded())) }
    static func prompt(_ prompt: InactivityPrompt) -> String {
        let time = prompt.stopsAt.formatted(date: .omitted, time: .shortened)
        if let app = prompt.app { return String(localized: "L’appel dans \(app) semble terminé. Sans réponse, l’enregistrement s’arrête à \(time).") }
        return String(localized: "Personne n’a parlé depuis \(minutes(prompt.silence)) min. Sans réponse, l’enregistrement s’arrête à \(time).")
    }
    static func stopped(callIn app: String) -> String {
        String(localized: "L’appel dans \(app) semble terminé. L’audio et les notes sont conservés.")
    }
    static func stopped(after silence: TimeInterval) -> String {
        String(localized: "Personne n’a parlé pendant \(minutes(silence)) min. L’audio et les notes sont conservés.")
    }
}
