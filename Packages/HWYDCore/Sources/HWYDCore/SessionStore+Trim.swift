import Foundation
import Darwin
import GRDB

extension SessionStore {
    /// Commit the new timeline and its private undo payload together. History
    /// and queued publications must stop exposing material outside that timeline.
    public func trim(_ item: Recording, selection: RecordingTrim, acceptingSuggestion: Bool = false, retention: AudioRetention = .never, now: Date) throws -> Recording {
        guard item.state != .recording, !item.isDemo, item.duration >= 60,
              RecordingTrim(start: selection.start, end: selection.end, in: item) == selection,
              item.hasAudio else { throw StoreError.conflict }
        if item.hasBeenTrimmed == true && item.trimExpiresAt == nil { try purgeExpiredTrims(now: now) }
        let chunks = try selection.prepareAudio(for: item, audio: audio)
        do {
            return try database.write { db in
                let id = item.id.uuidString
                let undoDeadline = item.trimExpiresAt ?? now.addingTimeInterval(24 * 3600)
                let expires = min(undoDeadline, AudioRetentionPolicy.expiry(of: item, retention: retention) ?? undoDeadline)
                guard expires > now else { throw StoreError.conflict }
                let prior = try Row.fetchOne(db, sql: "SELECT original, discarded, start, expires FROM recording_trim WHERE recording_id=?", arguments: [id])
                var archive = item
                var discarded: [AudioChunk] = []
                if let prior {
                    guard (prior["expires"] as Double) > now.timeIntervalSince1970 else { throw StoreError.conflict }
                    archive = try JSONDecoder().decode(Recording.self, from: prior["original"])
                    archive.mergeVisibleTranscript(from: item, offset: prior["start"])
                    discarded = try JSONDecoder().decode([AudioChunk].self, from: prior["discarded"])
                } else if item.transcriptState != .ready && item.segments.isEmpty {
                    archive.missingTranscriptRanges = [0..<item.duration]
                }
                let original = try JSONEncoder().encode(archive)
                let active = Set(chunks.map(\.id))
                discarded += item.audioChunks.filter { !active.contains($0.id) }
                let manifest = try JSONEncoder().encode(discarded)
                try db.execute(sql: """
                    INSERT INTO recording_trim(recording_id, original, start, expires, discarded) VALUES(?,?,?,?,?)
                    ON CONFLICT(recording_id) DO UPDATE SET original=excluded.original, start=start+excluded.start, discarded=excluded.discarded, expires=excluded.expires
                    """, arguments: [id, original, selection.start, expires.timeIntervalSince1970, manifest])
                var result = item
                result.audioChunks = chunks
                result.endedAt = item.endDate
                result.duration = selection.end - selection.start
                result.hasBeenTrimmed = true
                result.trimSupersedesRevision = item.revision
                let folder = try audio.sessionFolder(for: item.id)
                result.recoveryFirstSequence = max(item.recoveryFirstSequence ?? 0, CaptureContinuation.firstFreeSequence(in: folder.url))
                result.trimExpiresAt = expires
                result.restoreNeedsTranscription = archive.missingTranscriptRanges?.isEmpty == false
                result.missingTranscriptRanges = selection.retainedGaps(item.missingTranscriptRanges)
                if item.missingTranscriptRanges != nil && result.missingTranscriptRanges == nil { result.transcriptState = .ready }
                result.segments = selection.passages(in: item)
                let voices = Set(result.segments.compactMap(\.speakerID))
                result.speakers.removeAll { !voices.contains($0.id) }
                let passageIDs = Set(result.segments.map(\.id))
                result.splitProposals = item.splitProposals?.compactMap { proposal in
                    var kept = proposal
                    kept.segmentIDs.removeAll { !passageIDs.contains($0) }
                    return kept.segmentIDs.isEmpty ? nil : kept
                }
                let origins = Set(result.segments.compactMap(\.originalSpeakerID))
                result.absorbedSpeakers?.removeAll { !origins.contains($0.id) }
                for i in result.noteEntries.indices {
                    result.noteEntries[i].offset = max(0, min(result.duration, result.noteEntries[i].offset - selection.start))
                }
                result.boundaries = item.boundaries?.compactMap { boundary in
                    guard boundary.offset >= selection.start, boundary.offset < selection.end else { return nil }
                    var kept = boundary
                    kept.offset -= selection.start
                    return kept
                }
                result.transcriptVersion += 1
                if acceptingSuggestion, item.summaryProvenance?.structured.suggestedTrim == selection {
                    let ids = Set(result.segments.map(\.id))
                    result.summaryProvenance?.structured.retainEvidence(in: ids)
                    result.summaryProvenance?.structured.suggestedTrim = nil
                    if !item.summaryIsStale { result.summaryProvenance?.transcriptVersion = result.transcriptVersion }
                } else {
                    result.summary = nil
                    result.summaryProvenance = nil
                }
                try db.execute(sql: "DELETE FROM ui_recording_versions WHERE recording_id=?", arguments: [id])
                try db.execute(sql: "DELETE FROM export_outbox WHERE recording_id=?", arguments: [id])
                return try Self.persist(result, db: db)
            }
        } catch {
            let previous = Set(item.audioChunks.map(\.id))
            for chunk in chunks where !previous.contains(chunk.id) {
                try? FileManager.default.removeItem(at: audio.url(for: chunk))
            }
            throw error
        }
    }
}

extension SessionStore {
    public func nextTrimDeadline() throws -> Date? {
        try database.read { try Double.fetchOne($0, sql: "SELECT MIN(expires) FROM recording_trim").map(Date.init(timeIntervalSince1970:)) }
    }

    /// An interrupted cleanup keeps its manifest and can be retried.
    public func purgeExpiredTrims(now: Date) throws {
        guard try database.read({ try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM recording_trim WHERE expires<=?)", arguments: [now.timeIntervalSince1970]) }) == true else { return }
        let lock = open(directory.appendingPathComponent("pipeline.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw StoreError.invalidPath }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw StoreError.conflict }
        defer { flock(lock, LOCK_UN) }
        try database.write { db in
            for row in try Row.fetchAll(db, sql: "SELECT recording_id, discarded FROM recording_trim WHERE expires<=?", arguments: [now.timeIntervalSince1970]) {
                let id: String = row["recording_id"]
                let data: Data = row["discarded"]
                let discarded = try JSONDecoder().decode([AudioChunk].self, from: data)
                guard let payload = try Data.fetchOne(db, sql: "SELECT payload FROM ui_recordings WHERE id=?", arguments: [id]) else { continue }
                var item = try JSONDecoder().decode(Recording.self, from: payload)
                let livePaths = Set(item.audioChunks.map(\.relativePath))
                try SessionFiles(audio: audio).removeTrimCaches(id: item.id, chunks: discarded + item.audioChunks)
                for chunk in discarded where !livePaths.contains(chunk.relativePath) {
                    guard chunk.relativePath.hasPrefix(DataDirectoryAudio.relativeFolder(for: item.id) + "/") else { throw StoreError.invalidPath }
                    let url = try audio.url(for: chunk)
                    var files = [url]
                    if let sequence = CaptureContinuation.sequence(ofFile: chunk.relativePath) {
                        let folder = url.deletingLastPathComponent()
                        files.append(url.deletingPathExtension().appendingPathExtension("partial.caf"))
                        files.append(folder.appendingPathComponent(String(format: "%06d.json", sequence)))
                    }
                    for file in files where FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
                }
                try db.execute(sql: "DELETE FROM recording_trim WHERE recording_id=?", arguments: [id])
                if item.trimExpiresAt != nil {
                    item.trimExpiresAt = nil
                    item.restoreNeedsTranscription = nil
                    _ = try Self.persist(item, db: db)
                }
            }
        }
    }

    public func restoreTrim(_ item: Recording, now: Date) throws -> Recording {
        try database.write { db in
            guard item.hasAudio else { throw StoreError.conflict }
            let id = item.id.uuidString
            guard let row = try Row.fetchOne(db, sql: "SELECT original, start, discarded FROM recording_trim WHERE recording_id=? AND expires>?", arguments: [id, now.timeIntervalSince1970]) else { throw StoreError.conflict }
            let payload: Data = row["original"]
            let original = try JSONDecoder().decode(Recording.self, from: payload)
            let offset: Double = row["start"]
            var restored = item
            restored.duration = original.duration
            restored.audioChunks = original.audioChunks
            restored.boundaries = original.boundaries
            restored.trimExpiresAt = nil
            var combined = original
            combined.mergeVisibleTranscript(from: item, offset: offset)
            restored.segments = combined.segments
            restored.speakers = combined.speakers
            restored.absorbedSpeakers = combined.absorbedSpeakers
            let currentIDs = Set(item.segments.map(\.id))
            let pending = item.splitProposals ?? []
            let pendingIDs = Set(pending.map(\.id))
            let hidden = (original.splitProposals ?? []).filter { !pendingIDs.contains($0.id) && currentIDs.isDisjoint(with: $0.segmentIDs) }
            restored.splitProposals = pending + hidden
            if restored.splitProposals?.isEmpty == true { restored.splitProposals = nil }
            restored.missingTranscriptRanges = combined.missingTranscriptRanges
            if restored.missingTranscriptRanges?.isEmpty == false { restored.transcriptState = .pending }
            restored.restoreNeedsTranscription = nil
            let offsets = Dictionary(uniqueKeysWithValues: original.noteEntries.map { ($0.id, $0.offset) })
            for i in restored.noteEntries.indices {
                restored.noteEntries[i].offset = offsets[restored.noteEntries[i].id] ?? restored.noteEntries[i].offset + offset
            }
            restored.transcriptVersion += 1
            restored.summary = original.summary
            restored.summaryProvenance = original.summaryProvenance
            if !combined.summaryIsStale, combined.summaryProvenance?.inputHash == (try? SummaryPipeline.inputHash(restored)) {
                restored.summaryProvenance?.transcriptVersion = restored.transcriptVersion
            }
            // Keep a cleanup manifest for temporary boundary chunks until the next sweep.
            let discarded = try JSONDecoder().decode([AudioChunk].self, from: row["discarded"])
            let cleanup = try JSONEncoder().encode(discarded + item.audioChunks)
            try db.execute(sql: "UPDATE recording_trim SET discarded=?, expires=0 WHERE recording_id=?", arguments: [cleanup, id])
            return try Self.persist(restored, db: db)
        }
    }
}

private extension Recording {
    mutating func mergeVisibleTranscript(from current: Recording, offset: Double) {
        let visible = offset..<(offset + current.duration)
        segments.removeAll { $0.start >= visible.lowerBound && $0.end <= visible.upperBound }
        segments += current.segments.map { segment in
            var moved = segment
            moved.start += offset
            moved.end += offset
            moved.words = segment.words?.map { TranscriptWord(text: $0.text, start: $0.start + offset, end: $0.end + offset) }
            return moved
        }
        segments.sort { $0.start < $1.start }
        let active = Set(current.speakers.map(\.id))
        let used = Set(segments.compactMap(\.speakerID))
        speakers = current.speakers + speakers.filter { !active.contains($0.id) && used.contains($0.id) }
        let absorbed = current.absorbedSpeakers ?? []
        let absorbedIDs = Set(absorbed.map(\.id))
        absorbedSpeakers = absorbed + (absorbedSpeakers ?? []).filter { !absorbedIDs.contains($0.id) && !active.contains($0.id) }
        if absorbedSpeakers?.isEmpty == true { absorbedSpeakers = nil }
        if current.transcriptState == .ready || current.missingTranscriptRanges != nil {
            missingTranscriptRanges = missingTranscriptRanges?.flatMap { gap -> [Range<Double>] in
                guard gap.overlaps(visible) else { return [gap] }
                var remainder: [Range<Double>] = []
                if gap.lowerBound < visible.lowerBound { remainder.append(gap.lowerBound..<visible.lowerBound) }
                if gap.upperBound > visible.upperBound { remainder.append(visible.upperBound..<gap.upperBound) }
                return remainder
            }
            let gaps = (current.missingTranscriptRanges ?? []).map { ($0.lowerBound + offset)..<($0.upperBound + offset) }
            missingTranscriptRanges = ((missingTranscriptRanges ?? []) + gaps).sorted { $0.lowerBound < $1.lowerBound }
        }
        if missingTranscriptRanges?.isEmpty == true { missingTranscriptRanges = nil }
    }
}
