import Foundation

/// A stretch of one voice on its own track, in recording time.
public struct VoiceSpan: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) { self.start = start; self.end = end }
}

/// Per-voice review data for one recording. Derived from segments, never persisted.
public struct VoiceOverview: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case unidentified, proposed, confirmed, ignored, minor }
    public var speaker: Speaker
    public var segmentCount: Int
    public var speechDuration: Double
    public var spans: [VoiceSpan]
    public var id: UUID { speaker.id }
    public var state: State {
        if speaker.ignored { return .ignored }
        if speaker.isMinor { return .minor }
        if speaker.confirmed { return .confirmed }
        return speaker.proposedIdentity == nil ? .unidentified : .proposed
    }
}

/// Back-to-back playback of selected passages. `at` is the offset in the playlist, `from`/`to` in the recording.
public struct VoicePlaylist: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var from: Double
        public var to: Double
        public var at: Double
    }
    public private(set) var entries: [Entry] = []
    public private(set) var length: Double = 0
    /// Overlapping or close spans (within `mergeWithin`) are merged into continuous passages.
    /// `trailingPadding` extends each merged passage's end, bounded by `maxEnd` and the next passage.
    /// A short silence (`gap`) separates distinct passages.
    public init(spans: [VoiceSpan], gap: Double = 0.35, mergeWithin: Double = 0, trailingPadding: Double = 0, maxEnd: Double? = nil) {
        let tolerance = max(0, mergeWithin)
        var merged: [VoiceSpan] = []
        for span in spans.filter({ $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }).sorted(by: { $0.start < $1.start }) {
            let start = max(0, span.start)
            let end = maxEnd.map { min($0, span.end) } ?? span.end
            guard end > start else { continue }
            let clamped = VoiceSpan(start: start, end: end)
            if let last = merged.indices.last, clamped.start <= merged[last].end + tolerance {
                merged[last].end = max(merged[last].end, clamped.end)
            } else {
                merged.append(clamped)
            }
        }
        let padding = max(0, trailingPadding)
        if padding > 0 {
            for index in merged.indices {
                var padded = merged[index].end + padding
                if let maxEnd { padded = min(padded, maxEnd) }
                if index + 1 < merged.count { padded = min(padded, merged[index + 1].start) }
                merged[index].end = max(merged[index].end, padded)
            }
        }
        var cursor = 0.0
        for (index, span) in merged.enumerated() {
            if index > 0 { cursor += gap }
            entries.append(Entry(from: span.start, to: span.end, at: cursor))
            cursor += span.end - span.start
        }
        length = cursor
    }
    private init(entries: [Entry], length: Double) {
        self.entries = entries
        self.length = length
    }
    /// Recording time heard after `elapsed` seconds of playlist. Gaps report the next passage.
    public func recordingTime(atElapsed elapsed: Double) -> Double {
        for entry in entries {
            if elapsed < entry.at { return entry.from }
            if elapsed < entry.at + (entry.to - entry.from) { return entry.from + (elapsed - entry.at) }
        }
        return entries.last?.to ?? 0
    }
    /// Index of the entry heard at `elapsed` seconds of playlist. Gaps report the next passage.
    public func entryIndex(atElapsed elapsed: Double) -> Int? {
        guard !entries.isEmpty else { return nil }
        for (index, entry) in entries.enumerated() {
            if elapsed < entry.at { return index }
            if elapsed < entry.at + (entry.to - entry.from) { return index }
        }
        return entries.count - 1
    }
    /// Rebased sub-playlist starting at `entries[startIndex]`, keeping the exact spans and gaps.
    public func sliced(from startIndex: Int) -> VoicePlaylist {
        guard entries.indices.contains(startIndex) else { return VoicePlaylist(spans: []) }
        let base = entries[startIndex].at
        let rebased = entries[startIndex...].map { Entry(from: $0.from, to: $0.to, at: $0.at - base) }
        return VoicePlaylist(entries: rebased, length: max(0, length - base))
    }
}

/// Which part of a split voice keeps its current name.
public enum VoiceSplitSide: Equatable, Sendable { case before, after }

public enum VoiceReviewError: LocalizedError, Equatable {
    case unnamedMerge, sameVoice, nothingToSplit
    public var errorDescription: String? {
        switch self {
        case .nothingToSplit: String(localized: "Ce passage est le premier de cette voix : il n’y a rien à scinder avant lui.", bundle: .hwyd)
        case .unnamedMerge: String(localized: "Ces voix sont sur deux pistes différentes. Nommez d’abord l’une des deux.", bundle: .hwyd)
        case .sameVoice: String(localized: "Choisissez une autre voix.", bundle: .hwyd)
        }
    }
}

extension Recording {
    /// One entry per detected voice, in speaker order.
    public var voiceOverview: [VoiceOverview] {
        var bySpeaker: [UUID: [TranscriptSegment]] = [:]
        for segment in segments { if let id = segment.speakerID { bySpeaker[id, default: []].append(segment) } }
        return speakers.map { speaker in
            let owned = bySpeaker[speaker.id] ?? []
            return VoiceOverview(speaker: speaker, segmentCount: owned.count,
                                 speechDuration: owned.reduce(0) { $0 + max(0, $1.end - $1.start) },
                                 spans: owned.map { VoiceSpan(start: $0.start, end: $0.end) })
        }
    }

    /// The user states that two detected voices are one person.
    /// Same track: segments move to the target and the duplicate cluster disappears. Each segment
    /// remembers its first detected voice, so `separateSpeaker` can undo the merge later.
    /// Different tracks: clusters stay separate (channel categories differ) and share the name.
    /// This is a transcript correction only. It never creates or changes a voice print.
    public mutating func mergeSpeaker(_ sourceID: UUID, into targetID: UUID) throws {
        guard sourceID != targetID else { throw VoiceReviewError.sameVoice }
        guard let s = speakers.firstIndex(where: { $0.id == sourceID }),
              let t = speakers.firstIndex(where: { $0.id == targetID }) else { throw StoreError.notFound }
        let source = speakers[s], target = speakers[t]
        if source.source == target.source {
            for index in segments.indices where segments[index].speakerID == sourceID {
                if segments[index].originalSpeakerID == nil { segments[index].originalSpeakerID = sourceID }
                segments[index].speakerID = targetID
            }
            if !target.confirmed && source.confirmed { adoptIdentity(of: source, at: t) }
            absorbedSpeakers = (absorbedSpeakers ?? []).filter { $0.id != sourceID } + [source]
            speakers.remove(at: s)
        } else {
            guard let identity = target.confirmed ? target : source.confirmed ? source : nil else { throw VoiceReviewError.unnamedMerge }
            adoptIdentity(of: identity, at: s)
            adoptIdentity(of: identity, at: t)
        }
        transcriptVersion += 1
    }

    /// Voices once merged into this one whose passages it still holds.
    public func separableVoices(of speakerID: UUID) -> [Speaker] {
        let held = Set(segments.lazy.filter { $0.speakerID == speakerID }.compactMap(\.originalSpeakerID))
        return (absorbedSpeakers ?? []).filter { held.contains($0.id) }
    }

    /// Undoes a merge: the passages first detected as `absorbedID` and still held by `speakerID`
    /// return to that voice, which reappears as it was when merged.
    public mutating func separateSpeaker(_ absorbedID: UUID, from speakerID: UUID) throws {
        guard let a = absorbedSpeakers?.firstIndex(where: { $0.id == absorbedID }),
              speakers.contains(where: { $0.id == speakerID }) else { throw StoreError.notFound }
        let moved = segments.indices.filter { segments[$0].speakerID == speakerID && segments[$0].originalSpeakerID == absorbedID }
        guard !moved.isEmpty else { throw StoreError.notFound }
        for index in moved { segments[index].speakerID = absorbedID; segments[index].originalSpeakerID = nil }
        let voice = absorbedSpeakers!.remove(at: a)
        if absorbedSpeakers?.isEmpty == true { absorbedSpeakers = nil }
        // The voice kept the identity it had lent when merged: the other one gives it back.
        if voice.confirmed, let t = speakers.firstIndex(where: { $0.id == speakerID }), speakers[t].confirmed,
           speakers[t].label == voice.label, speakers[t].personID == voice.personID {
            speakers[t].confirmed = false; speakers[t].personID = nil; speakers[t].proposedIdentity = nil
            speakers[t].label = SummaryLanguage.current.voiceToName
        }
        var restored = voice
        restored.automatic = nil
        speakers.append(restored)
        transcriptVersion += 1
    }

    /// Passages of the voice heard at `segmentID`, on either side of it: the passage itself opens `after`.
    /// Nil when the passage has no voice.
    public func voiceSplit(at segmentID: UUID) -> (before: [TranscriptSegment], after: [TranscriptSegment])? {
        guard let pivot = segments.first(where: { $0.id == segmentID }), let speakerID = pivot.speakerID else { return nil }
        let owned = segments.filter { $0.speakerID == speakerID }
        return (owned.filter { $0.start < pivot.start }, owned.filter { $0.start >= pivot.start })
    }

    /// The user states that one detected voice held two people, one after the other: diarization reused
    /// the same voice for whoever took over. Passages from `segmentID` on, or those before it, move to a
    /// new voice on the same track, so the voice's current name stays on `keepingIdentity`.
    /// Transcript correction only: no voice print is read or written. Returns the new voice.
    @discardableResult
    public mutating func splitSpeaker(at segmentID: UUID, keepingIdentity side: VoiceSplitSide = .before) throws -> UUID {
        guard let split = voiceSplit(at: segmentID), let speakerID = segments.first(where: { $0.id == segmentID })?.speakerID
        else { throw StoreError.notFound }
        guard !split.before.isEmpty else { throw VoiceReviewError.nothingToSplit }
        return try moveToNewSpeaker(Set((side == .before ? split.after : split.before).map(\.id)), from: speakerID)
    }

    /// Gives this passage alone a new voice on its track. Returns the new voice.
    @discardableResult
    public mutating func assignNewSpeaker(to segmentID: UUID) throws -> UUID {
        guard let segment = segments.first(where: { $0.id == segmentID }) else { throw StoreError.notFound }
        return try moveToNewSpeaker([segmentID], from: segment.speakerID, source: segment.source)
    }

    /// `originalSpeakerID` is left alone: it names the voice a merge absorbed, which `separateSpeaker` restores.
    mutating func moveToNewSpeaker(_ ids: Set<UUID>, from speakerID: UUID?, source: AudioSource? = nil) throws -> UUID {
        let position = speakerID.flatMap { id in speakers.firstIndex { $0.id == id } }
        guard let source = source ?? position.map({ speakers[$0].source }) else { throw StoreError.notFound }
        let moved = segments.indices.filter { ids.contains(segments[$0].id) && segments[$0].speakerID == speakerID }
        guard !moved.isEmpty else { throw StoreError.notFound }
        let voice = Speaker(label: nextVoiceLabel(), source: source)
        for index in moved { segments[index].speakerID = voice.id }
        speakers.insert(voice, at: position.map { $0 + 1 } ?? speakers.endIndex)
        transcriptVersion += 1
        return voice.id
    }

    /// First "Voix N" no voice of the session, current or merged, already uses.
    func nextVoiceLabel() -> String {
        let language = SummaryLanguage.current
        let taken = Set((speakers + (absorbedSpeakers ?? [])).map(\.label))
        var number = speakers.count + 1
        while taken.contains(language.voiceLabel(number)) { number += 1 }
        return language.voiceLabel(number)
    }

    /// Shows the person voice memory proposes for each voice nobody confirmed or ignored. The
    /// proposal stays to be confirmed; the transcript version does not change. Returns how many
    /// voices received one. Matches naming an unknown person are dropped.
    @discardableResult
    public mutating func proposeIdentities(_ matches: VoiceMatches, people: [VoicePerson]) -> Int {
        var proposed = 0
        for index in speakers.indices where !speakers[index].confirmed && !speakers[index].ignored {
            guard let match = matches[speakers[index].id], let person = people.first(where: { $0.id == match.personID }) else { continue }
            speakers[index].proposedIdentity = match; speakers[index].label = person.name
            // A recognised voice is never minor, however brief.
            speakers[index].automatic = nil
            proposed += 1
        }
        return proposed
    }

    /// Names each proposed voice after its person, and drops the proposal of a person who can no
    /// longer be recognized: one who opposed, or whose print was erased. A transcription proposes
    /// from the prints it read; one erased or opposed while it ran must not come back as a
    /// suggestion. Returns how many were dropped.
    @discardableResult
    public mutating func resolveProposals(among people: [VoicePerson]) -> Int {
        var dropped = 0
        for index in speakers.indices where !speakers[index].confirmed {
            guard let match = speakers[index].proposedIdentity else { continue }
            if let person = people.first(where: { $0.id == match.personID && $0.recognitionEnabled && !$0.channels.isEmpty }) {
                speakers[index].label = person.name
            } else {
                speakers[index].proposedIdentity = nil; dropped += 1
            }
        }
        // The smaller part of a split proposal keeps its suggestion under the same rule.
        for index in (splitProposals ?? []).indices {
            guard let match = splitProposals![index].proposedIdentity,
                  !people.contains(where: { $0.id == match.personID && $0.recognitionEnabled && !$0.channels.isEmpty }) else { continue }
            splitProposals![index].proposedIdentity = nil; dropped += 1
        }
        return dropped
    }

    /// Confirms a voice as a known person: the one mutation behind the voice tiles, an enrollment
    /// and an MCP rename. The name is validated. An opposed person can be linked: opposition stops
    /// recognition and enrollment, not naming. Linking is not enrollment: no vector is read or written.
    public mutating func linkSpeaker(_ id: UUID, to person: VoicePerson) throws {
        guard let index = speakers.firstIndex(where: { $0.id == id }) else { throw StoreError.notFound }
        let name = person.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 120 else { throw StoreError.invalidName }
        if speakers[index].personID != person.id { speakers[index].memorized = false }
        speakers[index].label = name; speakers[index].personID = person.id
        speakers[index].confirmed = true; speakers[index].proposedIdentity = nil; speakers[index].automatic = nil
        transcriptVersion += 1
    }

    private mutating func adoptIdentity(of identity: Speaker, at index: Int) {
        speakers[index].label = identity.label; speakers[index].personID = identity.personID; speakers[index].memorized = false
        speakers[index].confirmed = true; speakers[index].proposedIdentity = nil; speakers[index].automatic = nil
    }

    /// Hides a voice that is not a participant (echo of the speakers, noise), or restores it.
    /// Segments are kept, so the change is reversible. Identity and voice prints are untouched.
    public mutating func setSpeakerIgnored(_ id: UUID, _ ignored: Bool) throws {
        guard let index = speakers.firstIndex(where: { $0.id == id }) else { throw StoreError.notFound }
        guard speakers[index].ignored != ignored else { return }
        speakers[index].ignored = ignored
        // The user decided: this is no longer the post-processing's call. A voice restored after
        // being set aside as an echo is a voice to name like any other.
        speakers[index].automatic = nil
        transcriptVersion += 1
    }

    /// Segments heard at `time`, on any track.
    public func segmentIDs(at time: Double) -> Set<UUID> {
        Set(segments.lazy.filter { $0.start <= time && time < $0.end }.map(\.id))
    }
}
