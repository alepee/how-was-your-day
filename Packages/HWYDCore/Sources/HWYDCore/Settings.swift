import Foundation

/// A value a settings store can hold. Stored as a property-list value, so the UserDefaults
/// adapter keeps the format earlier versions wrote.
public protocol SettingValue {
    /// Nil when the stored value is missing or of another type; the key's default applies.
    init?(storedValue: Any)
    /// Nil removes the stored value.
    var storedValue: Any? { get }
}

extension Bool: SettingValue {
    public init?(storedValue: Any) {
        // UserDefaults reads "YES", "true" and "1" as true, and so do these.
        if let value = storedValue as? Bool { self = value }
        else if let text = storedValue as? String { self = ["yes", "true", "1"].contains(text.lowercased()) }
        else { return nil }
    }
    public var storedValue: Any? { self }
}
extension Int: SettingValue {
    public init?(storedValue: Any) {
        if let value = storedValue as? Int { self = value }
        else if let text = storedValue as? String, let value = Int(text) { self = value }
        else { return nil }
    }
    public var storedValue: Any? { self }
}
extension String: SettingValue {
    public init?(storedValue: Any) { guard let value = storedValue as? String else { return nil }; self = value }
    public var storedValue: Any? { self }
}
extension Data: SettingValue {
    public init?(storedValue: Any) { guard let value = storedValue as? Data else { return nil }; self = value }
    public var storedValue: Any? { self }
}
extension Date: SettingValue {
    public init?(storedValue: Any) { guard let value = storedValue as? Date else { return nil }; self = value }
    public var storedValue: Any? { self }
}
extension Array: SettingValue where Element == String {
    public init?(storedValue: Any) { guard let value = storedValue as? [String] else { return nil }; self = value }
    public var storedValue: Any? { self }
}
extension Dictionary: SettingValue where Key == String, Value == String {
    public init?(storedValue: Any) { guard let value = storedValue as? [String: String] else { return nil }; self = value }
    public var storedValue: Any? { self }
}
extension Optional: SettingValue where Wrapped: SettingValue {
    public init?(storedValue: Any) { self = Wrapped(storedValue: storedValue) }
    public var storedValue: Any? { self?.storedValue }
}
/// Enumerations are stored as their raw value. An unknown raw value falls back to the key's default.
extension SettingValue where Self: RawRepresentable, RawValue: SettingValue {
    public init?(storedValue: Any) {
        guard let raw = RawValue(storedValue: storedValue) else { return nil }
        self.init(rawValue: raw)
    }
    public var storedValue: Any? { rawValue.storedValue }
}
extension SessionKind: SettingValue {}
public enum RecordingOverlayLayout: String, CaseIterable, Sendable, SettingValue {
    case hidden, horizontal, vertical
}

/// A typed preference: its stored name and the value used when nothing valid is stored.
public struct SettingKey<Value: SettingValue>: Sendable {
    public let name: String
    private let makeDefault: @Sendable () -> Value
    public var defaultValue: Value { makeDefault() }
    public init(_ name: String, default defaultValue: @autoclosure @escaping @Sendable () -> Value) {
        self.name = name; self.makeDefault = defaultValue
    }
}

/// The app's preferences. Each value is read and written through a typed `SettingKey`;
/// every key is declared once, in `SettingKey` below.
public protocol SettingsStore: AnyObject {
    func storedValue(forKey name: String) -> Any?
    /// Nil removes the value.
    func setStoredValue(_ value: Any?, forKey name: String)
}
extension SettingsStore {
    public func value<Value>(_ key: SettingKey<Value>) -> Value {
        storedValue(forKey: key.name).flatMap(Value.init(storedValue:)) ?? key.defaultValue
    }
    /// Whether something is stored under the key, valid or not.
    public func contains<Value>(_ key: SettingKey<Value>) -> Bool { storedValue(forKey: key.name) != nil }
    public func set<Value>(_ value: Value, for key: SettingKey<Value>) { setStoredValue(value.storedValue, forKey: key.name) }
    public func remove<Value>(_ key: SettingKey<Value>) { setStoredValue(nil, forKey: key.name) }
}

/// Preferences of the installed app, in a UserDefaults domain.
public final class UserDefaultsSettings: SettingsStore {
    public let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func storedValue(forKey name: String) -> Any? { defaults.object(forKey: name) }
    public func setStoredValue(_ value: Any?, forKey name: String) {
        if let value { defaults.set(value, forKey: name) } else { defaults.removeObject(forKey: name) }
    }
}

/// Preferences kept in memory only: previews, tests and isolated checks.
public final class InMemorySettings: SettingsStore {
    private var values: [String: Any]
    public init(_ values: [String: Any] = [:]) { self.values = values }
    public func storedValue(forKey name: String) -> Any? { values[name] }
    public func setStoredValue(_ value: Any?, forKey name: String) { values[name] = value }
}

// MARK: Keys
// The names are the UserDefaults keys earlier versions wrote; changing one loses the user's setting.

extension SettingKey where Value == String? {
    /// `AppearancePreference` raw value, read by the app.
    public static var appearance: Self { .init("appearancePreference", default: nil) }
    /// Words that exclude a calendar event from reminders. Nil until the user edits them.
    public static var calendarExclusions: Self { .init("calendar.exclusions", default: nil) }
}
extension SettingKey where Value == Date? {
    /// When the automatic summary was turned on: sessions recorded before are never summarized on their own.
    public static var summaryAutomaticSince: Self { .init("summary.automatic.since", default: nil) }
}
extension SettingKey where Value == SessionKind {
    public static var newSessionKind: Self { .init("newSession.kind", default: .exchange) }
}
extension SettingKey where Value == Data? {
    /// Encoded `RecordingShortcut`; empty data means the user cleared the shortcut.
    public static var recordingShortcut: Self { .init("shortcut.record", default: nil) }
}
extension SettingKey where Value == Bool {
    public static var diarizationEnabled: Self { .init("diarizationEnabled", default: false) }
    public static var summaryEnabled: Self { .init("summary.enabled", default: false) }
    /// Starts the summary on its own once a session is ready.
    public static var suggestTrim: Self { .init("summary.suggestTrim", default: true) }
    public static var summaryAutomatic: Self { .init("summary.automatic", default: false) }
    public static var calendarEnabled: Self { .init("calendar.enabled", default: false) }
    public static var calendarReminders: Self { .init("calendar.reminders", default: false) }
    /// The reminders that versions before the floating alert scheduled as notifications are gone.
    public static var calendarLegacyRemindersCleared: Self { .init("calendar.legacyRemindersCleared", default: false) }
    /// A capture in which nobody speaks for a while asks whether the user is done, then stops.
    public static var inactivityStop: Self { .init("capture.inactivityStop", default: true) }
    /// A capture whose call seems over asks whether the user is done, then stops.
    public static var endOfCallStop: Self { .init("capture.endOfCallStop", default: true) }
    /// Offers, reminders and questions show in a floating alert over every app instead of macOS
    /// notifications.
    public static var floatingAlerts: Self { .init("alerts.floating", default: false) }
}
extension SettingKey where Value == String {
    public static var summaryAgentCommand: Self { .init("summary.agent.command", default: ACPAgentPreset.claudeCode.command) }
    public static var summaryAgentDirectory: Self { .init("summary.agent.directory", default: "~") }
}
extension SettingKey where Value == [String: String] {
    /// The model chosen for each agent command; an agent missing here uses its own default.
    public static var summaryAgentModels: Self { .init("summary.agent.models", default: [:]) }
}
extension SettingKey where Value == RecordingOverlayLayout {
    /// A small floating panel shows the running capture over every app, with pause and stop.
    public static var recordingOverlay: Self { .init("capture.overlay", default: .hidden) }
}
extension SettingKey where Value == Int {
    /// Minutes before a meeting for its reminder.
    public static var calendarLeadMinutes: Self { .init("calendar.lead", default: 5) }
    /// Seconds a floating alert stays on screen without an answer; zero keeps it until answered.
    public static var floatingAlertSeconds: Self { .init("alerts.floating.seconds", default: 60) }
    /// Version of the guided tour last completed or skipped; zero when never seen.
    public static var onboardingVersion: Self { .init("onboarding.version", default: 0) }
}
extension SettingKey where Value == [String] {
    public static var seenConsentStamps: Self { .init("consent.seenStamps", default: []) }
    public static var calendarSelection: Self { .init("calendar.selected", default: []) }
    /// Legacy list of handled occurrences, removed at start.
    public static var calendarHandled: Self { .init("calendar.handled", default: []) }
}

/// How long a floating alert stays without an answer: one of the offered choices, a minute
/// otherwise, or until answered.
public struct FloatingAlertLifetime: Equatable, Hashable, Sendable {
    private static let offered = [30, 60, 120, 300, 0]
    public static let choices = offered.map(FloatingAlertLifetime.init(seconds:))
    public let seconds: Int
    public init(seconds: Int) {
        self.seconds = Self.offered.contains(seconds) ? seconds : SettingKey<Int>.floatingAlertSeconds.defaultValue
    }
    /// Nil until answered.
    public var duration: Duration? { seconds == 0 ? nil : .seconds(seconds) }
}

/// Preferences read from another store, changed in memory only: the examples read the user's
/// preferences and never write them, and a check can read a store it must not change.
public final class VolatileSettings: SettingsStore {
    private let base: SettingsStore
    /// Changes made here; `NSNull` marks a removed value.
    private var changes: [String: Any] = [:]
    public init(over base: SettingsStore) { self.base = base }
    public func storedValue(forKey name: String) -> Any? {
        guard let changed = changes[name] else { return base.storedValue(forKey: name) }
        return changed is NSNull ? nil : changed
    }
    public func setStoredValue(_ value: Any?, forKey name: String) { changes[name] = value ?? NSNull() }
}
