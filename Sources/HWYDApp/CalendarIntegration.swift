import AppKit
import Combine
import CryptoKit
@preconcurrency import EventKit
@preconcurrency import UserNotifications
import HWYDCore

@MainActor final class CalendarIntegration: ObservableObject {
    @Published var enabled: Bool
    @Published var reminders: Bool
    @Published var leadMinutes: Int
    @Published var excludedKeywords: String
    @Published var selectedCalendars: Set<String>
    @Published var calendars: [CalendarChoice] = []
    @Published var upcoming: [CalendarContext] = []
    @Published var status = String(localized: "Non connecté")
    @Published var busy = false
    /// Called with the event and whether to open its video link, or nil to only show the app.
    var onAction: ((CalendarContext?, Bool) -> Void)?
    private let settings: SettingsStore
    private var reminderAlerts: CalendarReminders?
    private let allowed: Bool
    private var active = false
    private var eventStore: EKEventStore?
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    /// Keeps App Nap from delaying the refresh that shows reminders while they are on.
    private var awake: NSObjectProtocol?
    private var refreshing = false
    /// Reminders scheduled as system notifications by earlier versions.
    static let legacyPrefix = "hwyd.meeting."
    static let legacyTestID = "hwyd.test"
    struct CalendarChoice: Identifiable { var id: String; var title: String; var account: String }

    /// False in demos and tests: no system calendar is read.
    var isAvailable: Bool { allowed }

    /// - Parameter alerts: where reminders show; nil unless `allowed`.
    init(settings: SettingsStore, allowed: Bool = false, alerts: (any AlertPresenter)? = nil) {
        self.settings = settings; self.allowed = allowed
        enabled = allowed && settings.value(.calendarEnabled)
        reminders = allowed && settings.value(.calendarReminders)
        let lead = settings.value(.calendarLeadMinutes)
        leadMinutes = [0, 1, 5, 10, 15].contains(lead) ? lead : SettingKey<Int>.calendarLeadMinutes.defaultValue
        excludedKeywords = settings.value(.calendarExclusions) ?? ""
        selectedCalendars = Set(settings.value(.calendarSelection))
        reminderAlerts = alerts.map { alerts in
            CalendarReminders(alerts: alerts) { [weak self] id, join in self?.activate(id, join: join) } open: { [weak self] in self?.onAction?(nil, false) }
        }
    }
    func start() {
        guard allowed, !active else { return }
        active = true
        // Legacy clicks suppressed an occurrence even after its recording was deleted.
        // Calendar reminders are independent of capture history.
        settings.remove(.calendarHandled)
        if !settings.value(.calendarLegacyRemindersCleared) { clearLegacyReminders(); settings.set(true, for: .calendarLegacyRemindersCleared) }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        Task { await refresh() }
    }
    func suspend() {
        active = false; timer?.invalidate(); timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        upcoming = []; calendars = []; eventStore = nil
        reminderAlerts?.clear(); stayAwake(false)
    }
    /// Asks for calendar access. The first time it is granted, meeting reminders are turned on as well;
    /// someone who chose before keeps their choice.
    func connect() async {
        guard await requestAccess(), !settings.contains(.calendarReminders) else { return }
        enableReminders()
    }
    private func requestAccess() async -> Bool {
        guard allowed, active, !busy else { return false }
        busy = true; defer { busy = false }
        do {
            let store = eventStore ?? EKEventStore(); eventStore = store
            guard try await store.requestFullAccessToEvents() else { status = String(localized: "Accès refusé. Autorisez HWYD dans Confidentialité et sécurité → Calendriers."); return false }
            guard active else { return false }
            enabled = true; settings.set(true, for: .calendarEnabled)
            await refresh()
            return true
        } catch { status = String(localized: "Calendrier : \(error.localizedDescription)"); return false }
    }
    func saveSettings() {
        guard allowed, active else { return }
        settings.set(enabled, for: .calendarEnabled)
        settings.set(reminders, for: .calendarReminders)
        settings.set(leadMinutes, for: .calendarLeadMinutes)
        settings.set(excludedKeywords, for: .calendarExclusions)
        settings.set(Array(selectedCalendars), for: .calendarSelection)
        Task { await refresh() }
    }
    func enableReminders() {
        guard allowed, active else { return }
        reminders = true
        saveSettings()
    }
    /// Reminders that earlier versions scheduled as system notifications would show next to the
    /// floating ones: the scheduled ones and the calendar's delivered ones go.
    private func clearLegacyReminders() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        Task {
            let delivered = await center.deliveredNotifications().map(\.request.identifier)
            center.removeDeliveredNotifications(withIdentifiers: delivered.filter { $0.hasPrefix(Self.legacyPrefix) || $0 == Self.legacyTestID })
        }
    }
    private func events(now: Date) -> [CalendarContext] {
        guard enabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let store = eventStore ?? EKEventStore(); eventStore = store
        let all = store.calendars(for: .event)
        calendars = all.map { .init(id: $0.calendarIdentifier, title: $0.title, account: $0.source.title) }
        let chosen = all.filter { selectedCalendars.contains($0.calendarIdentifier) }
        guard !chosen.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-86400), end: now.addingTimeInterval(7 * 86400), calendars: chosen)
        return store.events(matching: predicate).filter { event in
            !event.isAllDay && event.status != .canceled && event.endDate > now &&
            !(event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined } &&
            !MeetingRules.isExcluded(title: event.title ?? "", keywords: excludedKeywords)
        }.map { event in
            let identity = "\(event.calendar.calendarIdentifier)|\(event.calendarItemIdentifier)|\(event.startDate.timeIntervalSince1970)"
            let id = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
            let text = [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }.joined(separator: "\n")
            let participants = (event.attendees ?? []).map { person in
                let email = person.url.scheme?.lowercased() == "mailto" ? String(person.url.absoluteString.dropFirst(7)).components(separatedBy: "?")[0].removingPercentEncoding : nil
                return CalendarParticipant(name: person.name, email: email)
            }
            return CalendarContext(id: id, title: event.title ?? String(localized: "Réunion"), start: event.startDate, end: event.endDate,
                calendarTitle: event.calendar.title, details: event.notes, location: event.location,
                meetingURL: MeetingRules.meetingURL(in: text), participants: participants)
        }.sorted { $0.start < $1.start }
    }
    func refresh() async {
        guard allowed, active, !refreshing else { return }
        refreshing = true; defer { refreshing = false; remind() }
        guard enabled else { upcoming = []; status = String(localized: "Non connecté"); return }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            upcoming = []; calendars = []; status = String(localized: "Accès calendrier requis dans les réglages macOS."); return
        }
        upcoming = events(now: Date())
        status = calendars.isEmpty ? String(localized: "Aucun calendrier. Ajoutez votre compte Google dans Calendrier → Ajouter un compte.") : selectedCalendars.isEmpty ? String(localized: "Choisissez les calendriers à suivre.") : String(localized: "\(upcoming.count) réunion(s) dans les 7 prochains jours")
    }
    /// Run with each refresh, every 30 s: a reminder may show up to 30 s after its time.
    private func remind() {
        // Only while reminders can show: following calendars, with access.
        stayAwake(reminders && enabled && EKEventStore.authorizationStatus(for: .event) == .fullAccess)
        if reminders { reminderAlerts?.update(upcoming, minutes: leadMinutes, now: Date()) } else { reminderAlerts?.hide() }
    }
    private func stayAwake(_ on: Bool) {
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Meeting reminders")
        } else if !on, let awake {
            ProcessInfo.processInfo.endActivity(awake); self.awake = nil
        }
    }
    /// The last test reminder could not be shown: macOS notifications are refused for HWYD.
    @Published var testReminderFailed = false
    func sendTestReminder() {
        guard allowed, active, reminders else { return }
        testReminderFailed = false
        reminderAlerts?.showTest { [weak self] in self?.testReminderFailed = true }
    }
    /// `join` opens the event's video link before recording; otherwise HWYD only records.
    func activate(_ id: String, join: Bool = true) {
        guard allowed, active, enabled else { return }
        // Never record a stale or cancelled occurrence.
        guard let event = events(now: Date()).first(where: { $0.id == id }) else {
            status = String(localized: "Cette réunion n’est plus disponible ou a été déplacée."); onAction?(nil, false); return
        }
        onAction?(event, join)
    }
}
