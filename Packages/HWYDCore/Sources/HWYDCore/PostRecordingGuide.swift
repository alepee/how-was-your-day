import Foundation

/// The step a transcription run is at, as `hwyd-pipeline transcribe` reports it while it works.
/// `fraction` is set for the transcription only: the share of the session's audio already read.
public struct TranscriptionProgress: Codable, Equatable, Sendable {
    public enum Step: String, Codable, Sendable { case cleanup, transcription, voices }
    public var step: Step
    public var fraction: Double?
    public init(step: Step, fraction: Double? = nil) {
        self.step = step; self.fraction = fraction.map { min(1, max(0, $0)) }
    }
}

/// What the session page says under its player once a recording ends: where the processing
/// stands and what comes next. Nil when there is nothing left to follow: the guide fades out
/// instead of lingering on a « done » state.
///
/// Pure: the app gives it the session and what runs or waits now; it decides what to show.
public struct PostRecordingGuide: Equatable, Sendable {
    public enum Step: String, Equatable, Sendable { case cleanup, transcription, voices, summary }
    public enum StepState: Equatable, Sendable {
        case pending
        /// `fraction` when the step reports one; otherwise the step runs with no measure.
        case current(fraction: Double?)
        case done
        case failed
    }
    public struct Item: Equatable, Sendable {
        public var step: Step
        public var state: StepState
    }
    public enum Headline: Equatable, Sendable {
        /// Another session is processed first; `behind` is its title when known.
        case waiting(behind: String?, sessionID: UUID?)
        case processing(TranscriptionProgress.Step, fraction: Double?)
        /// The automatic summary starts once these voices are named.
        case voicesToName(Int)
        /// The automatic summary is about to start or waits behind other work.
        case summaryUpcoming
        case summarizing
        /// Voice work runs on the session after its transcript: memorizing or recognizing voices.
        case voiceWork(VoiceWork)
        /// The transcript is ready; `canSummarize` offers to generate the summary.
        case transcriptReady(canSummarize: Bool)
        case noSpeech
        case failed(detail: String?)
        case cancelled
    }

    /// The transcription of the session, as the app sees it now.
    public enum Transcription: Equatable, Sendable {
        case idle
        case queued(behind: String?, sessionID: UUID?)
        /// Running; `progress` is nil until the helper reports its first step.
        case running(TranscriptionProgress?)
        /// Stopped by the user in this run of the app; `at` is the last step reported.
        case cancelled(at: TranscriptionProgress.Step?)
        /// Failed in this run of the app, with the step it was at and the cause.
        case failed(at: TranscriptionProgress.Step?, detail: String?)
    }
    /// Voice work running on the session once its transcript is ready.
    public enum VoiceWork: Equatable, Sendable {
        /// Memorizing voices named with their voice kept; `person` is named when only one is left.
        case memorizing(person: String?, count: Int)
        case recognizing
    }
    /// The summary of the session, as the app sees it now.
    public enum Summary: Equatable, Sendable {
        /// No summary will come on its own and none can be asked for (turned off, not configured).
        case unavailable
        /// The user can ask for one.
        case onRequest
        /// The automatic summary will be requested once the session is ready for it.
        case automatic
        case queued
        case running
    }

    public var headline: Headline
    public var items: [Item]
    /// Voices kept after the separation, for the caption of a finished voice step.
    public var voiceCount: Int

    public var failed: Bool { if case .failed = headline { true } else { false } }

    /// - Parameters:
    ///   - fresh: the transcript was made in this run of the app and the user has not left the
    ///     session since. A ready transcript is followed only while fresh.
    ///   - separatesVoices: voice separation is on, so the run has a voice step.
    ///   - voiceWork: voice work running on the session now, if any.
    public init?(recording: Recording, transcription: Transcription, summary: Summary, fresh: Bool, separatesVoices: Bool,
                 voiceWork: VoiceWork? = nil) {
        guard !recording.isDemo, recording.state != .recording else { return nil }
        let voices = recording.voiceOverview.filter { $0.state != .ignored && $0.state != .minor }
        let hasVoiceStep = separatesVoices || !recording.speakers.isEmpty
        let summaryStep: Bool = switch summary { case .unavailable, .onRequest: false; case .automatic, .queued, .running: true }
        func items(_ states: [Step: StepState], summaryShown: Bool = summaryStep) -> [Item] {
            var steps: [Step] = [.cleanup, .transcription]
            if hasVoiceStep { steps.append(.voices) }
            if summaryShown { steps.append(.summary) }
            return steps.map { Item(step: $0, state: states[$0] ?? .pending) }
        }
        func upTo(_ step: TranscriptionProgress.Step?, last: StepState) -> [Step: StepState] {
            let order: [TranscriptionProgress.Step] = [.cleanup, .transcription, .voices]
            let reached = step ?? .transcription
            var states: [Step: StepState] = [:]
            for item in order {
                let step = Step(rawValue: item.rawValue)!
                if item == reached { states[step] = last; break }
                states[step] = .done
            }
            return states
        }
        voiceCount = voices.count
        switch transcription {
        case .queued(let behind, let id):
            headline = .waiting(behind: behind, sessionID: id); self.items = items([:]); return
        case .running(let progress):
            let step = progress?.step ?? .cleanup
            headline = .processing(step, fraction: step == .transcription ? progress?.fraction : nil)
            self.items = items(upTo(step, last: .current(fraction: step == .transcription ? progress?.fraction : nil))); return
        case .cancelled(let step):
            var states = upTo(step, last: .pending)
            if step == nil { states = [:] }
            headline = .cancelled; self.items = items(states); return
        case .failed(let step, let detail):
            headline = .failed(detail: detail); self.items = items(upTo(step, last: .failed)); return
        case .idle:
            break
        }
        // Failed in an earlier run of the app: the cause and the step are no longer known.
        if recording.transcriptState == .failed {
            headline = .failed(detail: nil); self.items = items(upTo(.transcription, last: .failed)); return
        }
        guard fresh, recording.transcriptState == .ready || recording.transcriptState == .unavailable else { return nil }
        let doneSteps: [Step: StepState] = [.cleanup: .done, .transcription: .done, .voices: .done]
        if !recording.heardSegments.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            headline = .noSpeech; self.items = items([.cleanup: .done, .transcription: .done], summaryShown: false)
            self.items.removeAll { $0.step == .voices }; return
        }
        // The voices are worked on again: the voice step runs, the summary waits for it.
        if let voiceWork, recording.summary == nil || summary == .running || summary == .queued {
            headline = .voiceWork(voiceWork)
            self.items = items(doneSteps.merging([.voices: .current(fraction: nil)]) { $1 }); return
        }
        switch summary {
        case .running:
            headline = .summarizing; self.items = items(doneSteps.merging([.summary: .current(fraction: nil)]) { $1 })
        case .queued:
            headline = .summaryUpcoming; self.items = items(doneSteps)
        case .automatic:
            // Done once the summary exists; it waits for the voices to be named otherwise.
            guard recording.summary == nil else { return nil }
            let pending = voices.filter { $0.state == .unidentified || $0.state == .proposed }.count
            headline = pending > 0 || !recording.voicesResolved ? .voicesToName(max(pending, 1)) : .summaryUpcoming
            self.items = items(doneSteps)
        case .onRequest:
            guard recording.summary == nil else { return nil }
            headline = .transcriptReady(canSummarize: true); self.items = items(doneSteps)
        case .unavailable:
            headline = .transcriptReady(canSummarize: false); self.items = items(doneSteps)
        }
    }
}
