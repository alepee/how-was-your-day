import AppKit
import AVFoundation
import Combine
import SwiftUI
import HWYDCore

@main struct HWYDApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppRoot.model
    @ObservedObject private var updater = AppRoot.updater
    var body: some Scene {
        MenuBarExtra {
            MenuContentView().environmentObject(model)
        } label: {
            if model.activeCaptureID != nil { Label(timeLabel(model.elapsed), systemImage: model.isCapturePaused ? "pause.circle" : "record.circle") }
            else { Image(systemName: "waveform") }
        }.menuBarExtraStyle(.window)
        .commands {
            CommandGroup(after: .appInfo) {
                if updater.isAvailable {
                    Button("Rechercher les mises à jour…") { updater.checkForUpdates() }.disabled(!updater.canCheckForUpdates)
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Réglages…") { model.showSettings = true; model.showWindow?() }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .help) {
                Button("Présentation de HWYD") { model.library(); model.onboarding.present(); model.showWindow?() }
                    .disabled(model.isDemoMode || model.activeCaptureID != nil)
            }
            CommandGroup(replacing: .newItem) {
                Button("Nouvelle session") { model.requestNewSession() }.keyboardShortcut("n")
                Button("Ouvrir les sessions") { model.showWindow?() }.keyboardShortcut("o")
            }
        }
    }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var mainWindow: NSWindow?
    private var notepad: NSPanel?
    private var recordingOverlay: RecordingOverlayPanel?
    private var floatingAlertPanel: FloatingAlertPanel?
    func applicationDidFinishLaunching(_ notification: Notification) {
        func check(_ run: @escaping @MainActor () async throws -> Void) {
            Task {
                do { try await run(); exit(0) }
                catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
            }
        }
        // The mode was read once, by the root. Synthetic modes return here and touch no user data.
        switch AppRoot.mode {
        case .asrTest(let directory): check { try await InteractionChecks.runTranscription(directory: directory) }; return
        case .uiTest(let directory): check { try await InteractionChecks.run(directory: directory) }; return
        case .selfTest(let directory, let seconds):
            do {
                guard seconds >= 2, seconds <= 14400 else { throw CaptureFailure(message: "Test duration must be between 2 and 14400 seconds") }
                try CoreAudioCapture.verifySyntheticCapture(audio: DataDirectoryAudio(directory: directory), seconds: seconds)
                FileHandle.standardOutput.write(Data("Synthetic two-track capture: PASS\n".utf8))
                try CoreAudioCapture.verifySyntheticResume(audio: DataDirectoryAudio(directory: directory))
                FileHandle.standardOutput.write(Data("Synthetic resumed capture: numbering, timeline and recovery: PASS\n".utf8))
                try CoreAudioCapture.verifySyntheticSealFailure(audio: DataDirectoryAudio(directory: directory))
                FileHandle.standardOutput.write(Data("Synthetic seal failure: PCM fallback, or the pair left out: PASS\n".utf8))
                try CoreAudioCapture.verifySyntheticSplitCapture(audio: DataDirectoryAudio(directory: directory))
                FileHandle.standardOutput.write(Data("Synthetic split-clock capture: PASS\n".utf8))
                try CoreAudioCapture.verifySyntheticSwitch(audio: DataDirectoryAudio(directory: directory))
                FileHandle.standardOutput.write(Data("Synthetic microphone switch: combined, split and back, one timeline: PASS\n".utf8))
                try CoreAudioCapture.verifySyntheticVoiceProcessing(audio: DataDirectoryAudio(directory: directory))
                FileHandle.standardOutput.write(Data("Synthetic built-in microphone held by a call: rebuilt and raised, one timeline: PASS\n".utf8))
                check { try await ImageTextChecks.runRecognition() }
            } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
        case .snapshot(let directory):
            // `--site` renders the screens of the public website instead of the review set.
            if CommandLine.arguments.contains("--site") { SiteShots.run(into: directory) } else { Snapshotter.run(into: directory) }
            NSApp.terminate(nil); return
        case .preview, .app: break
        }
        logLaunch()
        let model = AppRoot.model
        model.showWindow = { [weak self] in self?.openWindow() }
        model.openNotepad = { [weak self] in self?.openNotepad() }
        recordingOverlay = RecordingOverlayPanel(model: model)
        // Only the installed app on its own data takes the shortcut, follows the calendar and
        // checks for updates: a `--demo` instance must not take them from a real one running alongside.
        let ownsSystem = AppRoot.mode == .app(examples: false)
        if ownsSystem { model.enableRecordingShortcut() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in AppRoot.model.systemWillSleep() }
        }
        model.calendar.onAction = { [weak model] event, join in
            Task { @MainActor in
                guard let model else { return }
                await model.sessionLibrary.ready
                model.showWindow?()
                if let event { model.joinMeeting(event, openLink: join) }
            }
        }
        if ownsSystem {
            model.systemNotifications.claim()
            floatingAlertPanel = FloatingAlertPanel(center: model.floatingAlerts)
            model.microphoneAlerts.isShownInApp = { [weak self, weak model] in
                guard let self, let model, NSApp.isActive, model.microphoneOffer != nil else { return false }
                let capture = self.mainWindow?.isVisible == true && model.showsCaptureScreen
                return capture || self.notepad?.isVisible == true
            }
            model.inactivityAlerts.isShownInApp = { [weak self, weak model] in
                guard let self, let model, NSApp.isActive, model.inactivityPrompt != nil else { return false }
                let capture = self.mainWindow?.isVisible == true && model.showsCaptureScreen
                return capture || self.notepad?.isVisible == true
            }
            model.calendar.start()
            AppRoot.updater.start(isBusy: { [weak model] in model?.isBusy ?? false },
                                  busyChanges: model.$isBusy.removeDuplicates().map { _ in () }.eraseToAnyPublisher())
        }
        // ⌘V with an image on the pasteboard adds it to the capture notes; the text fields cannot paste images themselves.
        // Anything else (text, no capture, another screen) goes on to the focused field.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "v",
                  let key = NSApp.keyWindow, key === self.notepad || (key === self.mainWindow && AppRoot.model.showsCaptureScreen) else { return event }
            return AppRoot.model.pasteNoteImage() ? nil : event
        }
        openWindow()
        // Loads the user's store; the examples have nothing to load.
        Task {
            await model.load()
            #if DEBUG
            if model.isDemoMode, let example = model.recordings.first(where: { $0.recordingConsentExcerpt != nil }) {
                model.select(example)
            }
            #endif
        }
    }
    func openWindow() {
        NSApp.setActivationPolicy(.regular)
        if mainWindow == nil {
            let host = NSHostingView(rootView: RootView().environmentObject(AppRoot.model))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 790), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "How Was Your Day"; window.titlebarAppearsTransparent = true
            window.backgroundColor = .windowBackgroundColor
            window.contentView = host
            window.minSize = NSSize(width: 860, height: 690); window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("HWYDMainWindow"); window.center(); window.delegate = self
            mainWindow = window
        }
        mainWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        FileHandle.standardError.write(Data("HWYD window visible=\(mainWindow?.isVisible ?? false), frame=\(String(describing: mainWindow?.frame))\n".utf8))
    }
    func openNotepad() {
        if notepad == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 650), styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            panel.title = String(localized: "Notes de session"); panel.isFloatingPanel = true; panel.level = .floating
            // Opened on demand and closed by the user: it stays above every app, even when HWYD is not frontmost.
            panel.hidesOnDeactivate = false; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false; panel.minSize = NSSize(width: 460, height: 500)
            panel.contentView = NSHostingView(rootView: NotepadWindow().environmentObject(AppRoot.model))
            panel.center(); notepad = panel
        }
        notepad?.makeKeyAndOrderFront(nil)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        // Snapshot and test modes never act on external links.
        guard !AppRoot.mode.isSynthetic, let link = urls.lazy.compactMap(SessionLink.init).first else { return }
        openWindow()
        Task { await AppRoot.model.open(link) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppRoot.model
        if case .snapshot = AppRoot.mode { return .terminateNow }
        Diagnostics.lifecycle.info("termination requested, capturing \(model.activeCaptureID != nil), unsaved \(model.hasUnsavedChanges)")
        // The capture ends first, so its transcription request is cancelled with the rest.
        let stopping = model.stopCapture()
        Task {
            await stopping.value
            model.retentionPass?.cancel()
            model.cancelProcessing(); model.cancelSummary()
            await model.idle()
            await model.flush()
            if model.hasUnsavedChanges {
                Diagnostics.lifecycle.info("termination refused: unsaved changes")
                openWindow(); NSApp.reply(toApplicationShouldTerminate: false)
            } else {
                Diagnostics.lifecycle.info("termination accepted")
                NSApp.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { Diagnostics.lifecycle.info("will terminate") }
    /// What a later `log show` needs to tell this run apart: an end without « will terminate » was a
    /// kill (SIGKILL, a crash, the system), not a quit. SIGTERM is logged; SIGKILL cannot be.
    private func logLaunch() {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let devData = ProcessInfo.processInfo.environment["HWYD_DEV_DATA_DIRECTORY"] != nil
        Diagnostics.lifecycle.info("launch pid \(ProcessInfo.processInfo.processIdentifier), version \(version, privacy: .public), mode \(String(describing: AppRoot.mode), privacy: .public), bundle \(Bundle.main.bundlePath, privacy: .public), dev data \(devData)")
        Diagnostics.lifecycle.info("microphone authorization \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue) (0 undetermined, 1 restricted, 2 denied, 3 authorized)")
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        // Logged, then the default action as before: the process ends at once.
        term.setEventHandler {
            Diagnostics.lifecycle.info("SIGTERM received")
            signal(SIGTERM, SIG_DFL); raise(SIGTERM)
        }
        term.resume(); termSource = term
    }
    private var termSource: (any DispatchSourceSignal)?
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { openWindow(); return true }
}
struct NotepadWindow: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Group {
            if let recording = model.activeCapture { CaptureView(recording: recording, compact: true) }
            else { EmptyPanel(symbol: "checkmark.circle", title: String(localized: "Session terminée"), detail: String(localized: "Vos notes sont disponibles dans la bibliothèque.")) }
        }.foregroundStyle(Studio.text).background(Studio.background).preferredColorScheme(model.appearancePreference.colorScheme)
    }
}
