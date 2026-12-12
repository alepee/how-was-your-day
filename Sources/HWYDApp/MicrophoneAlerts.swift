import Combine
import Foundation
import HWYDCore

/// The capture's microphone questions and notices: during a meeting the user is in the meeting
/// app, not in HWYD. The offer of a new microphone carries « Basculer » and « Garder <micro> »;
/// closing it or not answering keeps the microphone. A newer offer replaces it, and an offer
/// answered in the app, or gone, withdraws it. It shows the way the user chose (`AlertPresenter`);
/// while the capture screen or the notepad shows the offer in the frontmost HWYD, a notification
/// only goes to the Notification Center, without a banner: the question is not asked twice.
@MainActor final class MicrophoneAlerts {
    static let offerID = "hwyd.microphone.offer"
    static let noticeID = "hwyd.microphone.notice"
    private let alerts: any AlertPresenter
    private var shown: MicrophoneOffer?
    private var changes: AnyCancellable?
    /// Whether the frontmost HWYD shows the pending offer (capture screen or notepad).
    var isShownInApp: @MainActor () -> Bool = { false }

    init(alerts: any AlertPresenter) { self.alerts = alerts }

    /// Follows the offers of `capture`; answers go back to it.
    func follow(_ capture: CaptureSession, open: @escaping @MainActor () -> Void) {
        changes = capture.$offer.sink { [weak self, weak capture] offer in
            MainActor.assumeIsolated {
                guard let self, let capture else { return }
                self.show(offer, answeredBy: capture, open: open)
            }
        }
        capture.onForcedSwitch = { [weak self] lost, next in self?.notice(lost: lost, next: next) }
    }
    private func show(_ offer: MicrophoneOffer?, answeredBy capture: CaptureSession, open: @escaping @MainActor () -> Void) {
        guard offer != shown else { return }
        shown = offer
        guard let offer else { alerts.withdraw(Self.offerID); return }
        let keep = offer.current.map { String(localized: "Garder \($0)") } ?? String(localized: "Garder le micro actuel")
        alerts.show(UserAlert(id: Self.offerID, symbol: "mic", title: String(localized: "Nouveau micro disponible : \(offer.device.name)"),
                              message: MicrophoneText.offer(offer),
                              actions: [.init(id: "switch", title: String(localized: "Basculer"), primary: true), .init(id: "keep", title: keep)],
                              opened: "open", closed: "keep", shownInApp: { [weak self] in self?.isShownInApp() == true }) { [weak capture] action in
            // Only the offer still pending: an older alert answers nothing.
            guard let capture, capture.offer?.id == offer.id else { return }
            switch action {
            case "switch": Task { await capture.acceptOffer() }
            case "keep": capture.declineOffer()
            case "open": open()
            default: break
            }
        })
    }
    private func notice(lost: MicrophoneDevice, next: MicrophoneDevice) {
        alerts.show(UserAlert(id: Self.noticeID, symbol: "mic", title: String(localized: "Micro changé"),
                              message: String(localized: "Le micro \(lost.name) n’est plus disponible. L’enregistrement continue sur \(next.name).")) { _ in })
    }
}

/// What the capture screen and the notifications say about microphones.
enum MicrophoneText {
    /// The question, and for a Bluetooth headset what its microphone does to what the user hears.
    static func offer(_ offer: MicrophoneOffer) -> String {
        [String(localized: "Basculer l’enregistrement sur ce micro ?"), bluetooth(offer.device)].compactMap { $0 }.joined(separator: "\n")
    }
    static func bluetooth(_ device: MicrophoneDevice) -> String? {
        device.transport == .bluetooth ? String(localized: "Utiliser le micro de ce casque le fait passer en mode appel : le son que vous entendez sera de moindre qualité.") : nil
    }
}
