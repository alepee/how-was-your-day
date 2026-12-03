import Foundation

/// When a capture asks whether the call it records ended, and when it stops.
public struct ConversationEndPolicy: Equatable, Sendable {
    /// How long an application holds the microphone before it counts as a call. A dictation is shorter.
    public var settle: TimeInterval
    /// How long every call application neither reads the microphone nor plays audio before asking.
    public var quiet: TimeInterval
    /// Time left to answer before the capture stops.
    public var countdown: TimeInterval
    public init(settle: TimeInterval, quiet: TimeInterval, countdown: TimeInterval) {
        self.settle = settle; self.quiet = quiet; self.countdown = countdown
    }
    public static let standard = ConversationEndPolicy(settle: 8, quiet: 60, countdown: 2 * 60)
}

/// Follows the applications that hold a call during a capture and tells when to ask whether it
/// ended. An application is in the call while it reads the microphone or plays audio: muted, it
/// may release the microphone and keep playing the others. Pure: the caller gives a monotonic time.
struct ConversationEndWatch {
    enum Step: Equatable {
        case none
        /// Every call application has been quiet for `quiet` seconds; `app` went quiet last.
        case ask(app: ConversationApp, quiet: TimeInterval)
        /// A call application is back: the question no longer stands.
        case withdraw
        /// The countdown ran out.
        case stop(app: ConversationApp)
    }
    private struct Call {
        var app: ConversationApp
        /// When it first read the microphone.
        var since: TimeInterval
        var quietSince: TimeInterval?
    }
    let policy: ConversationEndPolicy
    private var calls: [String: Call] = [:]
    private var askedAt: TimeInterval?
    /// The user answered « Pas encore »: nothing is asked until a call application comes back.
    private var declined = false

    init(policy: ConversationEndPolicy) { self.policy = policy }

    mutating func observe(_ activity: [AppAudioActivity], at now: TimeInterval) {
        let reading = Set(activity.filter(\.readsMicrophone).map(\.app)), playing = Set(activity.filter(\.playsAudio).map(\.app.id))
        for app in reading where calls[app.id] == nil { calls[app.id] = Call(app: app, since: now) }
        for (id, var call) in calls {
            let reads = reading.contains(call.app)
            call.quietSince = reads || playing.contains(id) ? nil : call.quietSince ?? now
            // Released before it settled: a dictation, not a call.
            calls[id] = reads || now - call.since >= policy.settle ? call : nil
        }
        if held(at: now).contains(where: { $0.quietSince == nil }) { declined = false }
    }

    private func held(at now: TimeInterval) -> [Call] { calls.values.filter { now - $0.since >= policy.settle } }

    mutating func check(at now: TimeInterval) -> Step {
        guard let last = held(at: now).max(by: { ($0.quietSince ?? .infinity) < ($1.quietSince ?? .infinity) }) else { return .none }
        let quiet = last.quietSince.map { now - $0 }
        if let askedAt {
            // A call application came back, even if it is quiet again since.
            guard let quiet, quiet >= policy.quiet else { self.askedAt = nil; return .withdraw }
            return now - askedAt >= policy.countdown ? .stop(app: last.app) : .none
        }
        guard !declined, let quiet, quiet >= policy.quiet else { return .none }
        askedAt = now
        return .ask(app: last.app, quiet: quiet)
    }

    /// The user answered « Pas encore ».
    mutating func keep() { askedAt = nil; declined = true }

    /// Counts the quiet time again from `now`: the capture resumed.
    mutating func reset(at now: TimeInterval) {
        askedAt = nil
        for (id, call) in calls where call.quietSince != nil { calls[id]?.quietSince = now }
    }
}
