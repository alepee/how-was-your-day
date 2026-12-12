import AppKit
import Combine
import HWYDCore
import SwiftUI

/// The floating alerts on screen and their timers: one per identifier, the newest replacing the
/// one it names. Each leaves after the lifetime chosen in the settings unless kept until answered.
@MainActor final class FloatingAlertCenter: ObservableObject, AlertPresenter {
    @Published private(set) var alerts: [UserAlert] = []
    /// Applies to the alerts shown from now on.
    var lifetime: FloatingAlertLifetime
    private var timers: [String: Task<Void, Never>] = [:]
    private let wait: (Duration) -> @Sendable () async throws -> Void

    convenience init(lifetime: FloatingAlertLifetime) { self.init(clock: ContinuousClock(), lifetime: lifetime) }
    /// Times the alerts on `clock`; a check passes a clock it advances itself.
    init<C: Clock<Duration>>(clock: C, lifetime: FloatingAlertLifetime) {
        self.lifetime = lifetime
        wait = { delay in
            let deadline = clock.now.advanced(by: delay)
            return { try await clock.sleep(until: deadline, tolerance: nil) }
        }
    }
    var shownIDs: Set<String> { Set(alerts.map(\.id)) }
    func show(_ alert: UserAlert) {
        withdraw(alert.id)
        Diagnostics.alerts.info("show \(alert.id, privacy: .private), lifetime \(self.lifetime.duration.map { "\($0)" } ?? "until answered", privacy: .public)")
        alerts.append(alert)
        AccessibilityNotification.Announcement(alert.title + ". " + alert.message).post()
        guard let duration = lifetime.duration else { return }
        let wait = wait(duration)
        timers[alert.id] = Task { [weak self] in
            try? await wait()
            guard !Task.isCancelled else { return }
            Diagnostics.alerts.info("expired \(alert.id, privacy: .private)")
            // Left unanswered, as when closed: an offer is declined, a question keeps its countdown.
            self?.close(alert.id, token: alert.token)
        }
    }
    func withdraw(_ id: String) {
        timers.removeValue(forKey: id)?.cancel()
        alerts.removeAll { $0.id == id }
    }
    /// Closed by the user or expired: answers `closed` when the alert has one. With `token`, only
    /// that presentation of the alert: one that replaced it stays.
    func close(_ id: String, token: UUID? = nil) {
        guard let alert = alerts.first(where: { $0.id == id && (token == nil || $0.token == token) }) else { return }
        withdraw(id)
        if let closed = alert.closed { alert.answer(closed) }
    }
    func withdraw(where condition: (String) -> Bool) {
        for alert in alerts where condition(alert.id) { withdraw(alert.id) }
    }
    /// With `token`, only that presentation of the alert: a card replaced since answers nothing.
    func answer(_ id: String, _ action: String, token: UUID? = nil) {
        guard let alert = alerts.first(where: { $0.id == id && (token == nil || $0.token == token) }) else {
            Diagnostics.alerts.info("answer \(UserAlert.logged(action), privacy: .public) to \(id, privacy: .private) ignored: no longer shown")
            return
        }
        Diagnostics.alerts.info("answer \(UserAlert.logged(action), privacy: .public) to \(id, privacy: .private)")
        withdraw(id)
        alert.answer(action)
    }
}

/// The panel holding the floating alerts, at the top center of the screen, over every space and
/// full-screen app. It never takes the focus from the call and asks to stay out of screen sharing.
@MainActor final class FloatingAlertPanel {
    private let center: FloatingAlertCenter
    private var panel: NSPanel?
    private var screen: NSScreen?
    private var changes: Set<AnyCancellable> = []
    init(center: FloatingAlertCenter) {
        self.center = center
        center.$alerts.map { $0.map(\.id) }.removeDuplicates().scan(([String](), [String]())) { ($0.1, $1) }
            .receive(on: DispatchQueue.main).sink { [weak self] earlier, ids in
                MainActor.assumeIsolated {
                    if ids.isEmpty { self?.hideAfterLastCard() } else if !Set(ids).subtracting(earlier).isEmpty { self?.show() }
                }
            }.store(in: &changes)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }.store(in: &changes)
    }
    /// Waits for the last card to slide away.
    private func hideAfterLastCard() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            MainActor.assumeIsolated { if self?.center.alerts.isEmpty == true { self?.panel?.orderOut(nil) } }
        }
    }
    /// On the screen under the pointer when a card arrives: HWYD is in the background, so the main
    /// screen may not be the one holding the call. Resizing keeps the panel on that screen.
    private func show() {
        let pointer = NSEvent.mouseLocation
        screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        if panel == nil {
            let host = FirstClickHostingView(rootView: FloatingAlertStack(center: center))
            host.sizingOptions = []
            host.onResize = { [weak self] in self?.place() }
            let panel = OverlayPanel(floating: host)
            panel.sharingType = .none
            self.panel = panel
        }
        place()
        panel?.orderFrontRegardless()
    }
    private func place() {
        guard let panel, let size = panel.contentView?.fittingSize else { return }
        if let screen, !NSScreen.screens.contains(screen) { self.screen = NSScreen.main }
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let frame = NSRect(x: (visible.midX - size.width / 2).rounded(), y: visible.maxY - size.height, width: size.width, height: size.height)
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
    }
}

struct FloatingAlertStack: View {
    @ObservedObject var center: FloatingAlertCenter
    var body: some View {
        VStack(spacing: 10) {
            ForEach(center.alerts) { alert in
                FloatingAlertCard(alert: alert, close: { center.close(alert.id, token: alert.token) }) { center.answer(alert.id, $0, token: alert.token) }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(12)
        .animation(.spring(duration: 0.3), value: center.alerts.map(\.id))
    }
}

struct FloatingAlertCard: View {
    let alert: UserAlert
    var close: () -> Void = {}
    let answer: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: alert.symbol).font(.system(size: Studio.Size.heading, weight: .semibold)).foregroundStyle(Studio.mint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(alert.title).font(.system(size: Studio.Size.body, weight: .semibold))
                    Text(alert.message).font(.system(size: Studio.Size.body)).foregroundStyle(Studio.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { close() } label: {
                    Image(systemName: "xmark").font(.system(size: Studio.Size.caption, weight: .semibold)).frame(width: 18, height: 18).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Studio.muted).accessibilityLabel("Fermer")
            }
            let main = alert.actions.filter(\.primary), others = alert.actions.filter { !$0.primary }
            ForEach(main) { action in
                Button { answer(action.id) } label: { Text(verbatim: action.title).lineLimit(1).frame(maxWidth: .infinity) }
                    .buttonStyle(StudioButtonStyle(primary: true, compact: true))
            }
            if !others.isEmpty {
                HStack(spacing: 8) {
                    ForEach(others) { action in
                        Button { answer(action.id) } label: { Text(verbatim: action.title).lineLimit(1).fixedSize() }
                            .buttonStyle(StudioButtonStyle(compact: true))
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(14).frame(width: 380, alignment: .leading)
        .background(Studio.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Studio.line))
        .foregroundStyle(Studio.text)
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { if let opened = alert.opened { answer(opened) } }
        .accessibilityElement(children: .contain)
    }
}

extension FloatingAlertLifetime {
    var title: String {
        duration?.formatted(.units(allowed: [.minutes, .seconds], width: .wide)) ?? String(localized: "Jusqu’à ma réponse")
    }
}
