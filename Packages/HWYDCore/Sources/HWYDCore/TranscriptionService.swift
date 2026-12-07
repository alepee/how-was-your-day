import Foundation

/// Turns a session's audio into a transcript. The app's adapter runs the bundled `hwyd-pipeline`;
/// `InMemoryTranscriptionService` answers in tests. Cancelling the calling task stops the work.
public protocol TranscriptionService: Sendable {
    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult
    /// Set when this adapter refuses every request in the current mode (the examples), with the
    /// reason told to the user before any work is queued. Nil for a working service.
    var refusal: WorkRefusal? { get }
}
extension TranscriptionService { public var refusal: WorkRefusal? { nil } }

extension Recording {
    /// Offsets of the capture boundaries on the session's timeline, oldest first: where echo
    /// cancellation starts over. Nil when the capture never changed.
    public var boundaryOffsets: [Double]? { boundaries.map { $0.map(\.offset) } }
}

extension TranscriptionRequest {
    /// The request for a session. The language is `language` when given, otherwise the session's
    /// choice, and French for sessions recorded before the choice existed. With automatic detection,
    /// candidates, fallback and installable languages come from `locales`, the languages the
    /// transcribing process can use.
    public init(session: Recording, language: String? = nil, diarize: Bool, locales: SpeechLocales,
                preferredLanguages: [String] = Locale.preferredLanguages) {
        self.init(recordingID: session.id, locale: language ?? session.speechLanguage ?? SpeechLanguage.defaultLocale,
                  chunks: session.audioChunks, diarize: diarize)
        echoResets = session.boundaryOffsets
        self = resolvingLanguages(locales, preferredLanguages: preferredLanguages)
    }
}

/// Records each request and answers with `respond`. No audio is read.
public actor InMemoryTranscriptionService: TranscriptionService {
    public private(set) var requests: [TranscriptionRequest] = []
    private let respond: @Sendable (TranscriptionRequest) async throws -> TranscriptionResult
    public init(_ respond: @escaping @Sendable (TranscriptionRequest) async throws -> TranscriptionResult) { self.respond = respond }
    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        requests.append(request)
        try Task.checkCancellation()
        return try await respond(request)
    }
}
