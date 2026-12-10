import Foundation

/// A selection in seconds on the current session timeline. A marker can sit at
/// the edge of overlapping passages only if it leaves every passage intact.
public struct RecordingTrim: Codable, Equatable, Sendable {
    public let start: Double
    public let end: Double

    init(missing range: Range<Double>) {
        start = range.lowerBound
        end = range.upperBound
    }

    public init?(start: Double, end: Double, in recording: Recording) {
        guard start.isFinite, end.isFinite, start >= 0, end <= recording.duration,
              end - start >= 10, start > 0 || end < recording.duration else { return nil }
        if !recording.segments.isEmpty {
            let boundaries = Self.boundaries(in: recording)
            guard boundaries.contains(start), boundaries.contains(end) else { return nil }
        }
        self.start = start
        self.end = end
    }

    /// The beginning and end of each run of overlapping speech. Both sides of
    /// a silent gap are available, even when a voice is hidden in the transcript.
    public static func boundaries(in recording: Recording) -> [Double] {
        var result: Set<Double> = [0, recording.duration]
        var run: Range<Double>?
        for segment in recording.segments.sorted(by: { $0.start < $1.start }) {
            let lower = max(0, segment.start)
            let upper = min(recording.duration, segment.end)
            guard lower < upper else { continue }
            if let current = run, lower < current.upperBound {
                run = current.lowerBound..<max(current.upperBound, upper)
            } else {
                if let current = run { result.insert(current.upperBound) }
                result.insert(lower)
                run = lower..<upper
            }
        }
        if let run { result.insert(run.upperBound) }
        return result.sorted()
    }

    func retainedGaps(_ gaps: [Range<Double>]?) -> [Range<Double>]? {
        let kept = (gaps ?? []).compactMap { gap -> Range<Double>? in
            let lower = max(start, gap.lowerBound), upper = min(end, gap.upperBound)
            return lower < upper ? (lower - start)..<(upper - start) : nil
        }
        return kept.isEmpty ? nil : kept
    }

    public func contains(_ passage: TranscriptSegment) -> Bool {
        passage.start >= start && passage.end <= end
    }

    /// Preserve passage and word identities while rebasing their timestamps.
    public func passages(in recording: Recording) -> [TranscriptSegment] {
        recording.segments.filter(contains).map { original in
            var passage = original
            passage.start -= start
            passage.end -= start
            passage.words = original.words?.map { word in
                TranscriptWord(text: word.text, start: word.start - start, end: word.end - start)
            }
            return passage
        }
    }
}

extension RecordingTrim {
    public func revalidatedSuggestion(in recording: Recording) -> Self? {
        let heard = recording.heardSegments.filter { contains($0) }.sorted { $0.start < $1.start }
        guard let first = heard.first, let last = heard.last,
              Self.suggestion(in: recording, first: first.id.uuidString, last: last.id.uuidString, consent: []) == self else { return nil }
        return self
    }

    static func suggestion(in recording: Recording, first: String, last: String, consent: [UUID]) -> Self? {
        let passages = recording.heardSegments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.sorted { $0.start < $1.start }
        guard !recording.isDemo, recording.hasAudio, recording.hasBeenTrimmed != true,
              recording.trimSuggestionDismissed != true,
              let head = passages.firstIndex(where: { $0.id.uuidString == first }),
              let tail = passages.firstIndex(where: { $0.id.uuidString == last }), head <= tail else { return nil }
        let protectedIDs = Set(consent + (recording.summaryProvenance?.structured.recordingConsentSegmentIDs ?? []))
        let start = head == 0 ? 0 : passages[head].start
        let end = tail == passages.count - 1 ? recording.duration : passages[tail].end
        func speech(_ passages: ArraySlice<TranscriptSegment>) -> Double {
            var covered = 0.0, seconds = 0.0
            for passage in passages {
                seconds += max(0, passage.end - max(covered, passage.start))
                covered = max(covered, passage.end)
            }
            return seconds
        }
        guard end - start >= 300, start == 0 || speech(passages[..<head]) >= 600,
              end == recording.duration || speech(passages[(tail + 1)...]) >= 600,
              let selection = Self(start: start, end: end, in: recording),
              recording.segments.filter({ protectedIDs.contains($0.id) }).allSatisfy(selection.contains) else { return nil }
        return selection
    }
}
