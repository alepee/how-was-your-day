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

    /// The voice of the far end when a single voice is heard there. Diarization leaves short replies
    /// ("oui", "vas-y") without a turn, so alignment cannot attribute them; when one voice speaks at
    /// the far end they can only be that person's. Only the system track qualifies: the microphone hears
    /// everyone in the room. Ignored voices count, so a track shared with a TV or a voice the user set
    /// aside stays ambiguous, and an ignored voice alone there speaks for no one. The calendar invitation does not decide: it often lists people who never
    /// join, and the agent checks the participants against the whole transcript.
    var soleTrackVoices: [AudioSource: UUID] {
        let voices = Set(segments.lazy.filter { $0.source == .system }.compactMap(\.speakerID))
        // A voice the user ignored never speaks for anyone, not even for passages without a voice.
        guard voices.count == 1, let voice = voices.first, speakers.first(where: { $0.id == voice })?.ignored != true else { return [:] }
        return [.system: voice]
    }

    /// The voice a passage is heard in: its own, or the only voice of its track.
    func voice(of segment: TranscriptSegment, soleVoices: [AudioSource: UUID]) -> UUID? {
        segment.speakerID ?? soleVoices[segment.source]
    }

    /// Check the citations structurally. Their meaning remains the agent's reading of the transcript.
    func recordingConsentSpan(for ids: [UUID]) -> ClosedRange<Double>? {
        if case .success(let span) = checkRecordingConsent(ids) { return span }
        return nil
    }

    /// The span of the cited exchange, or why the citations cannot stand. The checks stop at the end
    /// of the exchange: who speaks afterwards, and whether every later passage has a voice, is the
    /// agent's reading, as the prompt asks it to look for objections and later participants.
    func checkRecordingConsent(_ ids: [UUID]) -> Result<ClosedRange<Double>, RecordingConsentRejection> {
        let wanted = Set(ids)
        guard kind.involvesOthers else { return .failure(.init("un mémo vocal n'a pas d'autre participant")) } // l10n:ignore
        guard pendingSplitProposals.isEmpty else { return .failure(.init("une séparation de voix attend la réponse de l'utilisateur")) } // l10n:ignore
        guard wanted.count == ids.count, wanted.count >= 2 else { return .failure(.init("il faut au moins la demande et une réponse, sans doublon")) } // l10n:ignore
        let soleVoices = soleTrackVoices
        let speech = heardSegments.filter { $0.echoSuspect != true && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let cited = speech.filter { wanted.contains($0.id) }
        guard cited.count == wanted.count else { return .failure(.init("un passage cité est absent, vide ou probablement un écho")) } // l10n:ignore
        guard cited.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.start >= 0 && $0.start < $0.end }),
              let start = cited.map(\.start).min(), let end = cited.map(\.end).max() else { return .failure(.init("un passage cité n'a pas d'horodatage valide")) } // l10n:ignore
        guard end <= min(300, duration) else { return .failure(.init("l'échange doit finir dans les cinq premières minutes")) } // l10n:ignore
        guard end - start <= 90 else { return .failure(.init("l'échange dépasse 90 secondes de la demande à la dernière réponse")) } // l10n:ignore
        guard !(boundaries ?? []).contains(where: { $0.reason == .resumed && $0.offset < end }) else {
            return .failure(.init("l'enregistrement a repris avant la fin de l'échange")) // l10n:ignore
        }
        // Speech without a voice inside the exchange is left to the agent, which sees it as unidentified
        // and must not cite it, nor the exchange if it may be an objection or another person.
        guard cited.allSatisfy({ voice(of: $0, soleVoices: soleVoices) != nil }) else {
            return .failure(.init("un passage cité vient d'une voix non identifiée")) // l10n:ignore
        }
        let citedVoices = Set(cited.compactMap { voice(of: $0, soleVoices: soleVoices) })
        let heard = Set(speech.filter { $0.start < end }.compactMap { voice(of: $0, soleVoices: soleVoices) })
        guard citedVoices.count >= 2 else { return .failure(.init("les passages cités doivent venir d'au moins deux voix")) } // l10n:ignore
        let silent = heard.subtracting(citedVoices).compactMap { id in speakers.first { $0.id == id }?.label }
        guard silent.isEmpty else {
            return .failure(.init("voix entendue avant la fin de l'échange sans accord cité : \(silent.sorted().joined(separator: ", "))")) // l10n:ignore
        }
        return .success(start...end)
    }
}

/// Why cited consent passages were refused, in words the summary agent can act on: model-facing,
/// so French like the other submission errors (docs/localization.md).
struct RecordingConsentRejection: Error, Equatable {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}
