import Foundation

/// When a scheduled check may show an update the user already dismissed. Checks run every hour so
/// a release reaches users quickly; the prompt is a separate decision, so closing it does not bring
/// it back an hour later.
public enum UpdateReminder {
    /// How long a dismissed update stays quiet before scheduled checks show it again.
    public static let quietPeriod: TimeInterval = 24 * 3600

    /// A dismissal applies to the version that was shown: a newer release is shown at once.
    public static func mayShow(version: String, dismissedVersion: String?, dismissedAt: Date?, now: Date) -> Bool {
        guard let dismissedVersion, let dismissedAt, dismissedVersion == version else { return true }
        return now.timeIntervalSince(dismissedAt) >= quietPeriod
    }
}

/// The appcast embeds the notes of every release since 1.0.0, newest first, each under a
/// `# vX.Y.Z: theme` heading (`scripts/make-appcast.py`). The update prompt keeps only the
/// releases the user has not installed yet.
public enum ReleaseNotesHistory {
    private static let heading = try! NSRegularExpression(pattern: #"^(?:#\s+)?v(\d+)\.(\d+)\.(\d+)(?::|[ \t]*$)"#, options: .anchorsMatchLines)

    /// UTF-16 length of the leading part of `text` that covers releases newer than `installedVersion`,
    /// or nil when the text should be shown whole (unknown version, no older release in it, or
    /// nothing newer).
    public static func unseenLength(in text: String, installedVersion: String) -> Int? {
        guard let installed = version(installedVersion) else { return nil }
        let string = text as NSString
        for match in heading.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            let release = (1...3).map { Int(string.substring(with: match.range(at: $0))) ?? 0 }
            if !release.lexicographicallyPrecedes(installed) && release != installed { continue }
            return match.range.location > 0 ? match.range.location : nil
        }
        return nil
    }

    static func version(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".").map { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }
    }
}
