import Foundation

extension Recording {
    /// An agent can cite an observed exchange. Transcript changes invalidate its citations.
    public var recordingConsentExcerpt: ClosedRange<Double>? {
        guard state != .recording, transcriptState == .ready, let summaryProvenance,
              !(boundaries ?? []).contains(where: { $0.reason == .resumed && $0.at >= summaryProvenance.generatedAt }),
              summaryProvenance.transcriptVersion == transcriptVersion,
              let ids = summaryProvenance.structured.recordingConsentSegmentIDs else { return nil }
        return recordingConsentSpan(for: ids)
    }

    /// Each cited passage needs continuous coverage on the track where it was heard.
    public var hasRecordingConsentAudio: Bool {
        guard audioErasedAt == nil, let ids = summaryProvenance?.structured.recordingConsentSegmentIDs else { return false }
        let cited = segments.filter { ids.contains($0.id) }
        let chunks = audioChunks.sorted { $0.start < $1.start }
        return !cited.isEmpty && cited.allSatisfy { segment in
            var covered = segment.start
            for chunk in chunks where chunk.source == segment.source && chunk.start <= covered {
                covered = max(covered, chunk.start + chunk.duration)
            }
            return covered >= segment.end
        }
    }

    /// Check the citations structurally. Their meaning remains the agent's reading of the transcript.
    func recordingConsentSpan(for ids: [UUID]) -> ClosedRange<Double>? {
        let wanted = Set(ids)
        guard kind.involvesOthers, pendingSplitProposals.isEmpty, wanted.count == ids.count, wanted.count >= 2 else { return nil }
        let speech = heardSegments.filter { $0.echoSuspect != true && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let cited = speech.filter { wanted.contains($0.id) }
        let voices = Set(speech.compactMap(\.speakerID))
        guard cited.count == wanted.count, voices.count >= 2,
              speech.allSatisfy({ $0.speakerID != nil }),
              Set(cited.compactMap(\.speakerID)) == voices,
              cited.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.start < $0.end }),
              let start = cited.map(\.start).min(), let end = cited.map(\.end).max(),
              end <= min(300, duration), end - start <= 90,
              !(boundaries ?? []).contains(where: { $0.reason == .resumed && $0.offset < end }) else { return nil }
        return start...end
    }
}
