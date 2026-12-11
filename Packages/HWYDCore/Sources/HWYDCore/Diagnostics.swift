import os

/// Unified-log channels, read with `log stream --predicate 'subsystem == "dev.lepee.hwyd"'`.
/// Logs say what happened and to which application or session, never what was said: no transcript,
/// note or meeting title is written in clear (`privacy: .private`).
public enum Diagnostics {
    public static let subsystem = "dev.lepee.hwyd"
    /// Launch, termination requests and their outcome, permissions.
    public static let lifecycle = Logger(subsystem: subsystem, category: "lifecycle")
    /// Capture start, stop and its cause, end-of-call and silence questions.
    public static let capture = Logger(subsystem: subsystem, category: "capture")
    /// What other applications do with the microphone and the sound, proposals and their answers.
    public static let conversation = Logger(subsystem: subsystem, category: "conversation")
    /// Floating alerts shown, answered, closed or expired; meeting reminders.
    public static let alerts = Logger(subsystem: subsystem, category: "alerts")
}
