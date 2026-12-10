import Foundation

/// How long the audio of a session is kept after it ends. Transcript, notes and summary stay.
public enum AudioRetention: Int, CaseIterable, Sendable, SettingValue {
    case never = 0, oneDay = 1, oneWeek = 7, oneMonth = 30, threeMonths = 90

    /// The delay after the end of a session, nil when the audio is kept.
    public var delay: TimeInterval? { self == .never ? nil : TimeInterval(rawValue) * 86400 }

    public var title: String {
        switch self {
        case .never: String(localized: "Jamais", bundle: .hwyd)
        case .oneDay: String(localized: "Après 1 jour", bundle: .hwyd)
        case .oneWeek: String(localized: "Après 7 jours", bundle: .hwyd)
        case .oneMonth: String(localized: "Après 30 jours", bundle: .hwyd)
        case .threeMonths: String(localized: "Après 90 jours", bundle: .hwyd)
        }
    }
}

extension SettingKey where Value == AudioRetention {
    /// How long audio is kept. 30 days unless the user chose otherwise.
    public static var audioRetention: Self { .init("audio.retention", default: .oneMonth) }
}

/// Why a session past the retention delay still keeps its audio.
public enum AudioRetentionHold: Equatable, Sendable {
    case processing
    case failedTranscription
    case noTranscript
    case emptyTranscript
    case voicesToName(Int)
    case playing
    /// Nothing holds it back anymore: the next retention pass will erase its audio.
    case scheduled
}

/// Which sessions lose their audio, and when.
public enum AudioRetentionPolicy {
    private static func hasHeardSpeech(_ recording: Recording) -> Bool {
        recording.heardSegments.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// When the audio of `recording` is due to be erased under `retention`, nil when it is not:
    /// kept forever, already erased, without audio, an example, still recording, or without a transcript that heard speech (the
    /// audio is then all the session holds, or a retry may still find speech; the user can still erase it by hand). Never before
    /// recording can no longer resume (`SessionResume.window`), since resuming appends to that audio.
    public static func expiry(of recording: Recording, retention: AudioRetention) -> Date? {
        guard let delay = retention.delay, recording.hasAudio, !recording.isDemo, recording.state != .demo,
              recording.state != .recording, recording.transcriptState == .ready,
              hasHeardSpeech(recording) else { return nil }
        return recording.endDate.addingTimeInterval(max(delay, SessionResume.window))
    }

    /// Whether `recording` keeps audio that is past `retention` at `now`, whatever its transcript or voices. Cheap: callers
    /// check it before working out what holds the audio back.
    public static func isPastDelay(_ recording: Recording, retention: AudioRetention, now: Date) -> Bool {
        guard let delay = retention.delay, recording.hasAudio, !recording.isDemo, recording.state != .demo,
              recording.state != .recording else { return false }
        return recording.endDate.addingTimeInterval(max(delay, SessionResume.window)) <= now
    }

    /// Why `recording` still keeps its audio past `retention` at `now`, or nil when it is not past the delay or has no audio.
    public static func hold(
        of recording: Recording,
        retention: AudioRetention,
        now: Date,
        isProcessing: Bool = false,
        isPlaying: Bool = false,
        transcriptionFailed: Bool = false
    ) -> AudioRetentionHold? {
        guard isPastDelay(recording, retention: retention, now: now) else { return nil }
        if isProcessing { return .processing }
        if transcriptionFailed || recording.transcriptState == .failed { return .failedTranscription }
        if recording.transcriptState != .ready { return .noTranscript }
        if !hasHeardSpeech(recording) { return .emptyTranscript }
        let pending = recording.voiceOverview.filter { $0.state == .unidentified || $0.state == .proposed }.count
        if pending > 0 { return .voicesToName(pending) }
        if isPlaying { return .playing }
        return .scheduled
    }

    /// The sessions whose audio is due at `now`, oldest first. `isBlocked` holds back a session
    /// that still needs its audio (processing, voices to name, playback): it is erased on a later pass.
    public static func due(_ recordings: [Recording], retention: AudioRetention, now: Date,
                           isBlocked: (Recording) -> Bool = { _ in false }) -> [Recording] {
        recordings.compactMap { item in expiry(of: item, retention: retention).flatMap { $0 <= now ? item : nil } }
            .filter { !isBlocked($0) }
            .sorted { $0.endDate < $1.endDate }
    }
}
