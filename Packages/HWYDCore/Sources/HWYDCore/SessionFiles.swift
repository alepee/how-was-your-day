import AVFoundation
import Foundation

/// Files a session owns in the data directory, outside SQLite.
///
/// - `audio/<id lowercased>/` (`DataDirectoryAudio.relativeFolder`): CAF chunks of both tracks, partial chunks, sequence descriptors, manifest, recovery notes.
/// - `notes/<id lowercased>/` (`NoteImageFiles.relativeFolder`): images pasted into the notes, kept while the session exists.
/// - `cache/summaries/<ID>/`: summary checkpoints (extracted evidence, drafts).
/// - `cache/waveforms/<chunk id>-<bins>.json` (`DataDirectoryAudio.waveformFolder`): waveform envelopes, keyed by the first chunk of the session.
/// - `jobs/<uuid>/`: a transcription job (`request.json` names the session; result, log, echo and diarization scratch audio).
/// - `jobs/voice-<uuid>/`: a voice job (`request.json` embeds the session).
/// - `jobs/voice-audio-<uuid>/`: echo-cancelled scratch audio of a voice job, removed by the helper when it exits normally.
///
/// Voice fingerprints are not session files: they live in the keychain, per person, and are managed by the voice commands.
/// Every path is checked to stay inside the data directory, and a symbolic link is removed as a link, never followed.
public struct SessionFiles: Sendable {
    public struct Failure: Sendable, Equatable {
        public var path: String
        public var reason: String
    }
    public struct Report: Sendable, Equatable {
        /// Paths relative to the data directory.
        public var removed: [String] = []
        public var failures: [Failure] = []
        public var isComplete: Bool { failures.isEmpty }
    }

    /// The audio layout of the data directory: where session folders and waveforms are.
    public let audio: DataDirectoryAudio
    public var root: URL { audio.directory }
    public init(audio: DataDirectoryAudio) { self.audio = audio }
    private static let audioRoot = DataDirectoryAudio.audioRoot, waveforms = DataDirectoryAudio.waveformFolder

    /// Removes the files of session `id`. `chunks` are its audio chunks. Files still referenced by a session of `live` are kept.
    public func remove(id: UUID, chunks: [AudioChunk], keeping live: [Recording]) -> Report {
        var report = Report()
        let livePaths = Set(live.flatMap(\.audioChunks).map(\.relativePath))
        let liveChunkIDs = Set(live.flatMap(\.audioChunks).map(\.id))
        for chunk in chunks where chunk.relativePath.hasPrefix(Self.audioRoot + "/") && !livePaths.contains(chunk.relativePath) {
            remove(chunk.relativePath, into: &report)
        }
        let folder = DataDirectoryAudio.relativeFolder(for: id)
        if !livePaths.contains(where: { $0.hasPrefix(folder + "/") }) { remove(folder, into: &report) }
        remove("cache/summaries/" + id.uuidString, into: &report)
        remove(NoteImageFiles.relativeFolder(for: id), into: &report)
        let ownChunks = Set(chunks.map(\.id)).subtracting(liveChunkIDs)
        for name in entries(Self.waveforms) where waveformChunk(name).map(ownChunks.contains) == true {
            remove(Self.waveforms + "/" + name, into: &report)
        }
        for name in entries("jobs") where jobOwner(name) == id { remove("jobs/" + name, into: &report) }
        return report
    }

    /// Removes the audio of session `id` and keeps everything else: notes images, summary checkpoints and waveforms, so the
    /// player still draws the session. `chunks` are its audio chunks. Files still referenced by a session of `live` that has
    /// its audio are kept. Jobs of the session go too, since their scratch audio is a copy of it.
    public func removeAudio(id: UUID, chunks: [AudioChunk], keeping live: [Recording]) -> Report {
        var report = Report()
        let others = live.filter { $0.id != id && $0.hasAudio }
        let livePaths = Set(others.flatMap(\.audioChunks).map(\.relativePath))
        for chunk in chunks where chunk.relativePath.hasPrefix(Self.audioRoot + "/") && !livePaths.contains(chunk.relativePath) {
            remove(chunk.relativePath, into: &report)
        }
        let folder = DataDirectoryAudio.relativeFolder(for: id)
        if !livePaths.contains(where: { $0.hasPrefix(folder + "/") }) { remove(folder, into: &report) }
        for name in entries("jobs") where jobOwner(name) == id { remove("jobs/" + name, into: &report) }
        return report
    }

    /// Bytes the audio of every session takes on disk (`audio/`), symbolic links not followed.
    public func audioSize() -> Int64 {
        guard let url = contained(Self.audioRoot), let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            guard let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Derived copies may contain the entire recording, including removed speech.
    func removeTrimCaches(id: UUID, chunks: [AudioChunk]) throws {
        var report = Report()
        let ids = Set(chunks.map(\.id))
        remove("cache/summaries/" + id.uuidString, into: &report)
        for name in entries(Self.waveforms) where waveformChunk(name).map(ids.contains) == true {
            remove(Self.waveforms + "/" + name, into: &report)
        }
        for name in entries("jobs") where jobOwner(name) == id { remove("jobs/" + name, into: &report) }
        guard report.isComplete else { throw CocoaError(.fileWriteUnknown) }
    }

    /// How long an entry must stay untouched before the sweep may treat it as an orphan.
    public static let orphanQuietPeriod: TimeInterval = 3600

    /// Removes files that belong to no session of `live`: audio and summary folders of unknown sessions, waveforms of unknown chunks,
    /// jobs whose request names an unknown session, and voice scratch audio. Also the audio an erased session still has on disk. Anything it cannot attribute stays.
    /// An entry modified less than `quietPeriod` before `now`, itself or anything inside it, stays too: a capture that is
    /// starting writes its folder before its row reaches SQLite, so `live` cannot vouch for it. The sweep takes no capture lock.
    /// Call only while the helper cannot write, and never with an empty library: a missing or replaced database is not evidence
    /// that its sessions were deleted.
    public func removeOrphans(keeping live: [Recording], now: Date = .now, quietPeriod: TimeInterval = orphanQuietPeriod, protectedTrimPaths: Set<String> = []) -> Report {
        var report = Report()
        guard !live.isEmpty else { return report }
        let settled = { (relative: String) in isSettled(relative, before: now.addingTimeInterval(-quietPeriod)) }
        let liveIDs = Set(live.map(\.id))
        let livePaths = live.flatMap(\.audioChunks).map(\.relativePath)
        let liveChunkIDs = Set(live.flatMap(\.audioChunks).map(\.id))
        let retainedPaths = Set(livePaths).union(protectedTrimPaths)
        for item in live {
            let folder = DataDirectoryAudio.relativeFolder(for: item.id)
            let chunkPaths = Set(item.audioChunks.map(\.relativePath))
            for name in entries(folder) where name.hasSuffix(".caf") {
                let relative = folder + "/" + name
                // A seal or a recovery interrupted after the sealed copy took its place leaves the source partial chunk.
                // It goes once the session no longer records and names a sealed copy that reads.
                if name.hasSuffix(".partial.caf") {
                    let sealed = folder + "/" + name.dropLast(".partial.caf".count) + ".caf"
                    if item.state != .recording, chunkPaths.contains(sealed), settled(relative), readsAudio(sealed) { remove(relative, into: &report) }
                    continue
                }
                let prefix: Int
                if name.hasPrefix("trim-") { prefix = 5 }
                else if name.hasPrefix(".compact-") { prefix = 9 }
                else if name.hasPrefix(".seal-") { prefix = 6 }
                else { continue }
                guard UUID(uuidString: String(name.dropFirst(prefix).dropLast(4))) != nil,
                      !retainedPaths.contains(relative), settled(relative) else { continue }
                remove(relative, into: &report)
            }
        }
        for name in entries(Self.audioRoot) {
            let folder = Self.audioRoot + "/" + name
            guard let id = UUID(uuidString: name), !liveIDs.contains(id), !livePaths.contains(where: { $0.hasPrefix(folder + "/") }),
                  settled(folder) else { continue }
            remove(folder, into: &report)
        }
        for name in entries(NoteImageFiles.root) {
            guard let id = UUID(uuidString: name), !liveIDs.contains(id), settled(NoteImageFiles.root + "/" + name) else { continue }
            remove(NoteImageFiles.root + "/" + name, into: &report)
        }
        for name in entries("cache/summaries") {
            guard let id = UUID(uuidString: name), !liveIDs.contains(id), settled("cache/summaries/" + name) else { continue }
            remove("cache/summaries/" + name, into: &report)
        }
        for name in entries(Self.waveforms) {
            guard let chunk = waveformChunk(name), !liveChunkIDs.contains(chunk), settled(Self.waveforms + "/" + name) else { continue }
            remove(Self.waveforms + "/" + name, into: &report)
        }
        // Audio of erased sessions an interrupted or failed erasure left behind, unless a session with audio shares it.
        let kept = live.filter(\.hasAudio)
        let keptPaths = Set(kept.flatMap(\.audioChunks).map(\.relativePath))
        for item in live where item.audioErasedAt != nil {
            for chunk in item.audioChunks where chunk.relativePath.hasPrefix(Self.audioRoot + "/") && !keptPaths.contains(chunk.relativePath) {
                remove(chunk.relativePath, into: &report)
            }
            let folder = DataDirectoryAudio.relativeFolder(for: item.id)
            if !keptPaths.contains(where: { $0.hasPrefix(folder + "/") }) { remove(folder, into: &report) }
        }
        for name in entries("jobs") {
            let scratch = name.hasPrefix("voice-audio-") && UUID(uuidString: String(name.dropFirst("voice-audio-".count))) != nil
            guard scratch || jobOwner(name).map({ !liveIDs.contains($0) }) == true, settled("jobs/" + name) else { continue }
            remove("jobs/" + name, into: &report)
        }
        return report
    }

    /// The file named by `relative` is a regular file, not a link out of the folder, and opens as audio with at least one frame.
    private func readsAudio(_ relative: String) -> Bool {
        guard let url = contained(relative),
              (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeRegular,
              let file = try? AVAudioFile(forReading: url) else { return false }
        return file.length > 0
    }

    private var resolvedRoot: String { root.resolvingSymlinksInPath().standardizedFileURL.path }

    /// The entry named by `relative`, strictly inside the data directory. Only its parent is resolved.
    private func contained(_ relative: String) -> URL? {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.hasPrefix("/"), !parts.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        let url = root.appendingPathComponent(relative)
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let root = resolvedRoot
        guard parent == root || parent.hasPrefix(root + "/") else { return nil }
        return url
    }

    private func remove(_ relative: String, into report: inout Report) {
        guard let url = contained(relative) else {
            report.failures.append(.init(path: relative, reason: StoreError.invalidPath.localizedDescription)); return
        }
        // Does not follow a final symbolic link, unlike fileExists.
        guard (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil else { return }
        do { try FileManager.default.removeItem(at: url); report.removed.append(relative) }
        catch { report.failures.append(.init(path: relative, reason: error.localizedDescription)) }
    }

    /// True when the entry and everything inside it were last modified before `limit`. Links are not followed.
    private func isSettled(_ relative: String, before limit: Date) -> Bool {
        guard let url = contained(relative) else { return false }
        func modified(_ path: String) -> Date? { (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date }
        guard let own = modified(url.path), own < limit else { return false }
        guard let names = FileManager.default.subpaths(atPath: url.path) else { return true }
        // subpaths does not descend into symbolic links.
        return names.allSatisfy { modified(url.appendingPathComponent($0).path).map { $0 < limit } ?? false }
    }

    private func entries(_ relative: String) -> [String] {
        guard let url = contained(relative) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted()
    }

    private func waveformChunk(_ name: String) -> UUID? {
        guard name.hasSuffix(".json"), let dash = name.lastIndex(of: "-"),
              !name[name.index(after: dash)..<name.index(name.endIndex, offsetBy: -5)].isEmpty,
              name[name.index(after: dash)..<name.index(name.endIndex, offsetBy: -5)].allSatisfy(\.isNumber) else { return nil }
        return UUID(uuidString: String(name[..<dash]))
    }

    /// The session named by a job's request, nil when the folder is not a job or its request is unreadable.
    private func jobOwner(_ name: String) -> UUID? {
        struct Request: Decodable {
            struct Session: Decodable { var id: UUID }
            var recordingID: UUID?
            var recording: Session?
        }
        guard let folder = contained("jobs/" + name), (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              let data = try? Data(contentsOf: folder.appendingPathComponent("request.json")),
              let request = try? JSONDecoder().decode(Request.self, from: data) else { return nil }
        return request.recordingID ?? request.recording?.id
    }
}
