import AppKit
import Combine
import SwiftUI
import HWYDCore

/// The floating recording pill: the recording state and its levels on one band, then Pause, Notes, Screenshot and End.
struct RecordingOverlayView: View {
    /// Room left around the pill for its shadow. The pill is kept on screen, not this margin.
    nonisolated static let margin = EdgeInsets(top: 12, leading: 16, bottom: 22, trailing: 16)
    @EnvironmentObject var model: AppModel
    @StateObject private var end: EndConfirmation
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme
    init(end: EndConfirmation = EndConfirmation()) { _end = StateObject(wrappedValue: end) }

    var body: some View {
        let paused = model.isCapturePaused, vertical = model.recordingOverlay == .vertical
        let showBand = !vertical && model.windowNoteStatus != .idle
        let stack = vertical ? AnyLayout(VStackLayout(spacing: 9)) : AnyLayout(HStackLayout(spacing: 8))
        // The continuous capsule leaves stray segments at its ends when drawn by AppKit.
        let shape = Capsule(style: .circular)
        stack {
            stack {
                if paused {
                    HStack(spacing: 2) { ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 0.5).fill(Studio.muted).frame(width: 2.5, height: 9) } }.frame(width: 7)
                } else {
                    Circle().fill(Studio.copper).frame(width: 7, height: 7)
                }
                Text(Self.clock(model.elapsed)).font(.system(size: vertical ? Studio.Size.caption : Studio.Size.body, weight: .medium, design: .monospaced))
                    .monospacedDigit().tracking(-0.3).opacity(paused ? 0.45 : 1)
            }.allowsHitTesting(false)
                .accessibilityElement(children: .ignore).accessibilityLabel(statusLabel(paused: paused))
            separator(vertical)
            // The controls reserve the exact space for the band in either orientation.
            stack {
                HStack(spacing: vertical ? 6 : 8) {
                    meter("mic", level: model.micLevel, paused: paused, vertical: vertical, help: String(localized: "Votre micro"),
                          label: model.micLevel > Self.audible ? String(localized: "Votre micro capte du son") : String(localized: "Votre micro est silencieux"))
                    meter("speaker.wave.2", level: model.systemLevel, paused: paused, vertical: vertical, help: String(localized: "Les autres participants"),
                          label: model.systemLevel > Self.audible ? String(localized: "Le son de l’appel arrive") : String(localized: "Aucun son de l’appel"))
                }
                separator(vertical)
                let controls = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
                controls {
                    if paused {
                        PillButton(symbol: "record.circle", tint: Studio.onAccent, fill: Studio.mint, help: String(localized: "Reprendre"), label: String(localized: "Reprendre l’enregistrement")) { end.disarm(); model.toggleCapturePause() }
                    } else {
                        PillButton(symbol: "pause.fill", help: String(localized: "Pause"), label: String(localized: "Mettre en pause")) { end.disarm(); model.toggleCapturePause() }
                    }
                    // The detached notepad keeps the call in front, unlike the main window.
                    PillButton(symbol: "note.text", help: String(localized: "Ouvrir les notes"), label: String(localized: "Ouvrir les notes")) { end.disarm(); model.openNotepad?() }
                    windowNoteButton(vertical)
                }
            }
            .frame(minWidth: vertical ? nil : 170) // Room for the French prompt and Cancel.
            .opacity(showBand ? 0 : 1)
            .allowsHitTesting(!showBand)
            .accessibilityHidden(showBand)
            .overlay { if showBand { windowNoteBand } }
            separator(vertical)
            endButton(vertical)
        }
        .foregroundStyle(Studio.text)
        .padding(vertical ? EdgeInsets(top: 14, leading: 0, bottom: 6, trailing: 0) : EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 4))
        .frame(width: vertical ? 52 : nil, height: vertical ? nil : 32)
        .background(WindowDragArea(help: nil))
        .background(shape.fill(Studio.surface).shadow(color: shadow, radius: 9, y: 6))
        .overlay(shape.strokeBorder(Studio.line).allowsHitTesting(false))
        .overlay(shape.stroke(hairline, lineWidth: 0.5).padding(-0.25).allowsHitTesting(false))
        .opacity(hovering || model.windowNoteStatus != .idle ? 1 : 0.82)
        .onHover { hovering = $0 }
        .padding(Self.margin)
        .fixedSize()
        .preferredColorScheme(model.appearancePreference.colorScheme)
        .accessibilityElement(children: .contain)
        .task(id: model.windowNoteStatus) {
            switch model.windowNoteStatus {
            case .idle, .saving: break
            case .picking: AccessibilityNotification.Announcement(String(localized: "Quelle fenêtre ?")).post()
            case .failed(let reason): AccessibilityNotification.Announcement(reason).post()
            case .added:
                AccessibilityNotification.Announcement(String(localized: "Capture ajoutée aux notes")).post()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                model.clearWindowNoteFeedback()
            }
        }
    }

    private static let audible: Float = 0.05
    private var shadow: Color { colorScheme == .dark ? .black.opacity(0.45) : Color(hex: 0x141e1c).opacity(0.18) }
    private var hairline: Color { colorScheme == .dark ? .black.opacity(0.6) : Color(hex: 0x141e1c).opacity(0.12) }

    /// m:ss under an hour, h:mm:ss beyond.
    static func clock(_ seconds: Double) -> String {
        let value = max(0, Int(seconds.isFinite ? seconds : 0))
        return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) : String(format: "%02d:%02d", value / 60, value % 60)
    }
    private func statusLabel(paused: Bool) -> String {
        let spoken = Duration.seconds(max(0, Int(model.elapsed))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
        return paused ? String(localized: "En pause, \(spoken)") : String(localized: "Enregistrement en cours, \(spoken)")
    }
    private func separator(_ vertical: Bool) -> some View {
        Rectangle().fill(Studio.line).frame(width: vertical ? 22 : 1, height: vertical ? 1 : 16).padding(vertical ? .vertical : .horizontal, vertical ? 0 : 2).allowsHitTesting(false)
    }
    private func meter(_ symbol: String, level: Float, paused: Bool, vertical: Bool, help: String, label: String) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Image(systemName: symbol).font(.system(size: Studio.Size.caption)).imageScale(.small).foregroundStyle(Studio.muted)
            LevelBars(level: paused ? 0 : level, paused: paused)
        }
        .overlay(WindowDragArea(help: help))
        .accessibilityElement(children: .ignore).accessibilityLabel(label)
    }
    private func startWindowNote() {
        end.disarm()
        model.captureWindowNote()
    }

    private func cancelWindowNote() {
        // A second click on the original glyph must not cancel the picker.
        if let event = NSApp.currentEvent, event.type == .leftMouseUp, event.clickCount > 1 { return }
        end.disarm()
        model.cancelWindowNote()
    }

    /// The narrow pill keeps the meters, Pause and Notes in place.
    @ViewBuilder private func windowNoteButton(_ vertical: Bool) -> some View {
        switch vertical ? model.windowNoteStatus : .idle {
        case .idle:
            let action = String(localized: "Capturer une fenêtre et l’ajouter aux notes")
            PillButton(help: action, label: action, action: startWindowNote) { WindowCaptureGlyph() }
        case .picking:
            let cancel = String(localized: "Annuler la capture")
            PillButton(symbol: "xmark", tint: Studio.mint, fill: Studio.inset, help: cancel, label: cancel, action: cancelWindowNote)
        case .saving:
            ProgressView().controlSize(.small).frame(width: 24, height: 24).accessibilityLabel("Ajout aux notes…")
        case .added:
            Image(systemName: "checkmark").foregroundStyle(Studio.mint).frame(width: 24, height: 24)
                .accessibilityLabel("Capture ajoutée aux notes").help("Capture ajoutée aux notes")
        case .failed(let reason):
            let retry = String(localized: "Réessayer")
            PillButton(symbol: "arrow.clockwise", tint: Studio.copper, fill: Studio.copper.opacity(0.16),
                       help: reason + " " + retry, label: retry, action: startWindowNote).accessibilityValue(reason)
        }
    }

    private var windowNoteBand: some View {
        HStack(spacing: 5) {
            switch model.windowNoteStatus {
            case .idle: EmptyView()
            case .picking:
                WindowCaptureGlyph().foregroundStyle(Studio.mint).accessibilityHidden(true)
                Text("Quelle fenêtre ?").frame(maxWidth: .infinity, alignment: .leading)
                bandButton(String(localized: "Annuler"), action: cancelWindowNote).accessibilityLabel("Annuler la capture")
            case .saving:
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("Ajout aux notes…").frame(maxWidth: .infinity, alignment: .leading)
            case .added:
                Image(systemName: "checkmark").foregroundStyle(Studio.mint).frame(width: 16, height: 16).accessibilityHidden(true)
                Text("Ajoutée aux notes").frame(maxWidth: .infinity, alignment: .leading)
            case .failed(let reason):
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Studio.copper).frame(width: 16, height: 16)
                    .help(reason).accessibilityLabel(reason)
                Text("Échec").help(reason).accessibilityHidden(true).frame(maxWidth: .infinity, alignment: .leading)
                bandButton(String(localized: "Réessayer"), retry: true, action: startWindowNote)
                let close = String(localized: "Fermer")
                PillButton(symbol: "xmark", help: close, label: close) { end.disarm(); model.clearWindowNoteFeedback() }
            }
        }
        .font(.system(size: Studio.Size.caption, weight: .medium))
        .lineLimit(1)
    }

    private func bandButton(_ title: String, retry: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: Studio.Size.caption, weight: .semibold))
                .foregroundStyle(retry ? Studio.copper : Studio.text)
                .padding(.horizontal, 6).frame(height: 24)
                .background(retry ? Studio.copper.opacity(0.16) : Studio.inset, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(PillPressStyle()).fixedSize()
    }

    @ViewBuilder private func endButton(_ vertical: Bool) -> some View {
        if end.armed {
            Button(action: confirmEnd) {
                HStack(spacing: 5) {
                    Image(systemName: "stop.fill").font(.system(size: Studio.Size.caption)).imageScale(.small)
                    // The vertical pill is too narrow for the word: the filled copper carries the state, the tooltip the instruction.
                    if !vertical { Text(String(localized: "overlay.end.armed", defaultValue: "Terminer", comment: "Armed End button of the recording pill: a second click ends the session")).font(.system(size: Studio.Size.caption, weight: .semibold)) }
                }
                .foregroundStyle(Studio.onAccent).padding(.horizontal, vertical ? 0 : 9).frame(minWidth: 24, minHeight: 24)
                .background(Studio.copper, in: RoundedRectangle(cornerRadius: 7)).contentShape(RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(PillPressStyle()).help(String(localized: "Cliquer encore pour terminer")).accessibilityLabel(String(localized: "Confirmer la fin de la session"))
        } else {
            PillButton(symbol: "stop.fill", tint: Studio.copper, hoverFill: Studio.copper.opacity(0.14), help: String(localized: "Terminer la session"), label: String(localized: "Terminer la session"), action: confirmEnd)
        }
    }
    private func confirmEnd() {
        if end.press() { model.stopCapture(reveal: false) } else { AccessibilityNotification.Announcement(String(localized: "Terminer ?")).post() }
    }
}

/// The end of a session in two steps: a first press arms it for a few seconds, a second press within that window confirms.
@MainActor final class EndConfirmation: ObservableObject {
    static let window: Duration = .seconds(4)
    @Published private(set) var armed = false
    private let wait: (Duration) -> @Sendable () async throws -> Void
    private var timeout: Task<Void, Never>?

    convenience init() { self.init(clock: ContinuousClock()) }
    /// Times the window on `clock`; a check passes a clock it advances itself.
    init<C: Clock<Duration>>(clock: C) {
        wait = { delay in
            let deadline = clock.now.advanced(by: delay)
            return { try await clock.sleep(until: deadline, tolerance: nil) }
        }
    }
    /// Returns true when this press confirms the end, false when it only arms it.
    func press() -> Bool {
        if armed { disarm(); return true }
        armed = true
        let sleep = wait(Self.window)
        timeout = Task { [weak self] in
            do { try await sleep() } catch { return }
            self?.disarm()
        }
        return false
    }
    func disarm() { timeout?.cancel(); timeout = nil; armed = false }
}

/// Four level bars: they say that sound arrives, not how loud it is.
private struct LevelBars: View {
    let level: Float
    let paused: Bool
    private static let pattern: [Double] = [0.5, 0.9, 0.6, 0.8]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.pattern.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(paused ? Studio.muted.opacity(0.45) : Studio.mint)
                    .frame(width: 2, height: paused ? 2 : max(2, 14 * Self.pattern[i] * min(1, Double(level) * 1.4)))
            }
        }.frame(height: 14).animation(.easeOut(duration: 0.12), value: level).accessibilityHidden(true)
    }
}

/// Four viewfinder corners around the title bar and outline of a window.
private struct WindowCaptureGlyph: View {
    var body: some View {
        ZStack {
            ForEach(0..<4) { corner in
                Path { path in
                    path.move(to: CGPoint(x: 1.2, y: 5))
                    path.addArc(tangent1End: CGPoint(x: 1.2, y: 1.2), tangent2End: CGPoint(x: 5, y: 1.2), radius: 2.2)
                    path.addLine(to: CGPoint(x: 5, y: 1.2))
                }
                .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .rotationEffect(.degrees(Double(corner) * 90))
            }
            RoundedRectangle(cornerRadius: 1.2).stroke(lineWidth: 1.05).frame(width: 7.2, height: 6.2)
            Rectangle().frame(width: 7.2, height: 2).offset(y: -2)
        }.frame(width: 16, height: 16)
    }
}

private struct PillButton<Glyph: View>: View {
    var tint: Color = Studio.text
    var fill: Color?
    var hoverFill: Color = Studio.inset
    let help: String
    let label: String
    let action: () -> Void
    @ViewBuilder let glyph: () -> Glyph
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            glyph().font(.system(size: Studio.Size.body)).foregroundStyle(tint).frame(width: 24, height: 24)
                .background(fill ?? (hovering ? hoverFill : .clear), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(PillPressStyle()).onHover { hovering = $0 }.help(help).accessibilityLabel(label)
    }
}

private extension PillButton where Glyph == Image {
    init(symbol: String, tint: Color = Studio.text, fill: Color? = nil, hoverFill: Color = Studio.inset,
         help: String, label: String, action: @escaping () -> Void) {
        self.init(tint: tint, fill: fill, hoverFill: hoverFill, help: help, label: label, action: action) { Image(systemName: symbol) }
    }
}

private struct PillPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
}

extension RecordingOverlayLayout {
    var title: String {
        switch self {
        case .hidden: String(localized: "Masquée")
        case .horizontal: String(localized: "Horizontale")
        case .vertical: String(localized: "Verticale")
        }
    }
}

@MainActor final class RecordingOverlayPanel {
    private let model: AppModel
    private let end = EndConfirmation()
    private var panel: OverlayPanel?
    private var changes: Set<AnyCancellable> = []
    init(model: AppModel) {
        self.model = model
        // `@Published` emits before the value changes: wait for it so the pill is sized for the new layout.
        model.showsRecordingOverlay.receive(on: DispatchQueue.main).sink { [weak self] visible in
            MainActor.assumeIsolated { if visible { self?.show() } else { self?.end.disarm(); self?.panel?.orderOut(nil) } }
        }.store(in: &changes)
        // A screen plugged in, unplugged or rearranged may leave the pill outside every screen: bring it back.
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.fitContent() }
        }.store(in: &changes)
    }
    private func show() {
        end.disarm()
        if panel == nil {
            let panel = OverlayPanel(floating: RecordingOverlayView(end: end).environmentObject(model)) { [weak self] in self?.fitContent() }
            // Hiding HWYD (Cmd-H) does not stop the recording: its witness stays.
            panel.canHide = false
            // A frame saved on a screen that is gone lands outside every screen: `fitContent` brings it home.
            if !panel.setFrameUsingName("HWYDRecordingOverlay"), let screen = NSScreen.main?.visibleFrame {
                panel.setFrame(RecordingOverlayPlacement.home(panel.fittingSize, on: screen), display: false)
            }
            panel.setFrameAutosaveName("HWYDRecordingOverlay")
            self.panel = panel
        }
        // The restored frame may carry the size of the other layout, or straddle a screen edge: resize it and bring it fully on screen.
        fitContent()
        panel?.orderFrontRegardless()
    }
    private func fitContent() {
        guard let panel else { return }
        let size = panel.fittingSize
        let frame = panel.onScreen(NSRect(x: panel.frame.minX, y: panel.frame.maxY - size.height, width: size.width, height: size.height))
        guard frame != panel.frame else { return }
        panel.setFrame(frame, display: true)
    }
}

/// Where the panel holding the pill goes, in screen coordinates. Frames include the shadow margin; the pill itself is kept on screen.
enum RecordingOverlayPlacement {
    /// The default spot: the top right of `screen`.
    static func home(_ size: NSSize, on screen: NSRect) -> NSRect {
        let margin = RecordingOverlayView.margin
        return NSRect(x: screen.maxX - size.width + margin.trailing - 16, y: screen.maxY - size.height + margin.top - 12, width: size.width, height: size.height)
    }
    /// Moves `frame` fully within `target`, else within the screen it mostly lies on. On no screen, it goes home on `main`.
    static func frame(_ frame: NSRect, screens: [NSRect], main: NSRect?, target: NSRect? = nil) -> NSRect {
        func overlap(_ screen: NSRect) -> CGFloat { let shared = screen.intersection(frame); return shared.isNull ? 0 : shared.width * shared.height }
        guard let screen = target ?? screens.filter({ overlap($0) > 0 }).max(by: { overlap($0) < overlap($1) }) else {
            return main.map { home(frame.size, on: $0) } ?? frame
        }
        let margin = RecordingOverlayView.margin
        var frame = frame
        frame.origin.x = min(max(frame.minX, screen.minX - margin.leading), screen.maxX - frame.width + margin.trailing)
        frame.origin.y = min(max(frame.minY, screen.minY - margin.bottom), screen.maxY - frame.height + margin.top)
        return frame
    }
}

private extension NSWindow {
    /// Moves `frame` so the pill it holds lies fully within the visible frame of `target`, else of the screen it mostly lies on, else at home on the main screen.
    func onScreen(_ frame: NSRect, _ target: NSScreen? = nil) -> NSRect {
        RecordingOverlayPlacement.frame(frame, screens: NSScreen.screens.map(\.visibleFrame), main: NSScreen.main?.visibleFrame, target: target?.visibleFrame)
    }
}

private struct WindowDragArea: NSViewRepresentable {
    let help: String?
    func makeNSView(context: Context) -> NSView { let view = DragView(); view.toolTip = help; return view }
    func updateNSView(_ view: NSView, context: Context) { view.toolTip = help }
    private final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private var grab: NSPoint?
        override func mouseDown(with event: NSEvent) { grab = event.locationInWindow }
        override func mouseDragged(with event: NSEvent) {
            guard let window, let grab else { return }
            let pointer = NSPoint(x: window.frame.minX + event.locationInWindow.x, y: window.frame.minY + event.locationInWindow.y)
            let screen = NSScreen.screens.first { $0.frame.contains(pointer) }
            window.setFrameOrigin(window.onScreen(NSRect(origin: NSPoint(x: pointer.x - grab.x, y: pointer.y - grab.y), size: window.frame.size), screen).origin)
        }
        override func mouseUp(with event: NSEvent) { grab = nil }
    }
}

/// A borderless panel over every space and full-screen app that never takes the focus; its
/// content draws its own background and shadow.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// The size `content` asks for, rounded down as AppKit does for the window.
    var fittingSize: NSSize {
        let size = contentView?.fittingSize ?? .zero
        return NSSize(width: size.width.rounded(.down), height: size.height.rounded(.down))
    }
    /// `onResize` is called when `content` may ask for another size: the owner places the panel.
    convenience init<Content: View>(floating content: Content, onResize: @escaping @MainActor () -> Void) {
        let host = FirstClickHostingView(rootView: content)
        // With no sizing option the fitting size is zero and the panel gets placed as an empty one.
        // The other options would let the content resize the window behind the owner's back.
        host.sizingOptions = [.intrinsicContentSize]
        host.onResize = onResize
        self.init(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true; level = .floating; hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false; isMovable = false
        backgroundColor = .clear; isOpaque = false; hasShadow = false
        contentView = host
    }
}

final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    var onResize: (@MainActor () -> Void)?
    private var resizePending = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        guard !resizePending else { return }
        resizePending = true
        DispatchQueue.main.async { [weak self] in self?.resizePending = false; self?.onResize?() }
    }
}
