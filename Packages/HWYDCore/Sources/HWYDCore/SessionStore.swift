import Foundation
import Darwin
import GRDB

/// The GRDB adapter of `RecordingRepository`, shared by the app, `hwyd-mcp` and `hwyd-pipeline`.
/// One `DatabaseQueue` per process, rollback journal, `synchronous=FULL` (see docs/data-model.md § 1).
/// Bootstrap UI schema: one JSON payload per session. Production pipeline migrations remain a separate milestone.
public actor SessionStore: RecordingRepository {
    /// Revisions only, for the library's change check: transcripts are not decoded.
    public func revisions() throws -> [UUID: Int] {
        try database.read { db in
            var result: [UUID: Int] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT id, revision FROM ui_recordings") {
                if let id = UUID(uuidString: row["id"]) { result[id] = row["revision"] }
            }
            return result
        }
    }
    let database: DatabaseQueue
    public nonisolated let directory: URL
    public init(directory: URL, readOnly: Bool = false, migrate: Bool = true) throws {
        self.directory = directory
        if readOnly || !migrate {
            guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("hwyd.sqlite").path) else { throw IntegrationError("STORE_NOT_INITIALIZED") }
        } else { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        var config = Configuration()
        config.busyMode = .timeout(5)
        config.readonly = readOnly
        // Every commit reaches the disk before it returns; the explicit setting does not depend on the SQLite build.
        config.prepareDatabase { try $0.execute(sql: "PRAGMA synchronous = FULL") }
        database = try DatabaseQueue(path: directory.appendingPathComponent("hwyd.sqlite").path, configuration: config)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("ui_v001_sessions") { db in
            try db.execute(sql: """
                CREATE TABLE ui_recordings (
                    id TEXT PRIMARY KEY NOT NULL,
                    started_at REAL NOT NULL,
                    revision INTEGER NOT NULL,
                    payload BLOB NOT NULL
                );
                CREATE INDEX ui_recordings_date ON ui_recordings(started_at DESC, id);
                CREATE TABLE ui_recording_versions (
                    recording_id TEXT NOT NULL REFERENCES ui_recordings(id) ON DELETE CASCADE,
                    revision INTEGER NOT NULL,
                    payload BLOB NOT NULL,
                    PRIMARY KEY (recording_id, revision)
                );
                """)
        }
        migrator.registerMigration("ui_v002_people") { db in
            try db.execute(sql: "CREATE TABLE voice_people(id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL)")
        }
        migrator.registerMigration("ui_v003_integrations") { db in
            try db.execute(sql: """
                CREATE VIRTUAL TABLE recording_search USING fts5(recording_id UNINDEXED, artifact UNINDEXED, text, tokenize='unicode61 remove_diacritics 2');
                CREATE TABLE integration_settings(key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
                CREATE TABLE mutation_receipts(id TEXT PRIMARY KEY NOT NULL, fingerprint TEXT NOT NULL, payload BLOB NOT NULL);
                CREATE TABLE export_outbox(recording_id TEXT NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL, PRIMARY KEY(recording_id, revision));
                CREATE TABLE export_deletions(recording_id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL);
                CREATE TABLE integration_sequence(id INTEGER PRIMARY KEY CHECK(id=1), seq INTEGER NOT NULL);
                INSERT INTO integration_sequence VALUES (1,0);
                """)
            for data in try Data.fetchAll(db, sql: "SELECT payload FROM ui_recordings") {
                let item = try JSONDecoder().decode(Recording.self, from: data)
                try Self.index(item, db: db)
            }
        }
        migrator.registerMigration("ui_v004_read_only_mcp") { db in
            // MCP clients no longer write: their receipts and the setting that allowed them go.
            try db.execute(sql: """
                DROP TABLE mutation_receipts;
                DELETE FROM integration_settings WHERE key='mcp_writes_enabled';
                """)
        }
        migrator.registerMigration("ui_v005_recording_trim") { db in
            try db.execute(sql: """
                CREATE TABLE recording_trim (
                    recording_id TEXT PRIMARY KEY REFERENCES ui_recordings(id) ON DELETE CASCADE,
                    original BLOB NOT NULL,
                    start REAL NOT NULL,
                    expires REAL NOT NULL,
                    discarded BLOB NOT NULL
                )
                """)
        }
        migrator.registerMigration("ui_v006_note_image_text") { try Self.createImageTexts($0) }
        if !readOnly && migrate { try migrator.migrate(database) }
        else {
            let names = try database.read { try String.fetchAll($0, sql: "SELECT identifier FROM grdb_migrations") }
            guard Set(names) == Set(["ui_v001_sessions", "ui_v002_people", "ui_v003_integrations", "ui_v004_read_only_mcp", "ui_v005_recording_trim", "ui_v006_note_image_text"]) else { throw IntegrationError("SCHEMA_MISMATCH") }
        }
    }
    public func all() throws -> [Recording] {
        try database.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM ui_recordings ORDER BY started_at DESC, id")
                .map { try JSONDecoder().decode(Recording.self, from: $0) }
        }
    }
    @discardableResult public func save(_ recording: Recording) throws -> Recording {
        try database.write { db in try Self.persist(recording, db: db) }
    }
    static func persist(_ recording: Recording, db: Database) throws -> Recording {
        let oldData = try Data.fetchOne(db, sql: "SELECT payload FROM ui_recordings WHERE id=?", arguments: [recording.id.uuidString])
        let old = try oldData.map { try JSONDecoder().decode(Recording.self, from: $0) }
        var updated = try recording.committed(over: old)
        if updated.state == .recording, updated.trimExpiresAt != nil {
            try db.execute(sql: "UPDATE recording_trim SET expires=0 WHERE recording_id=?", arguments: [updated.id.uuidString])
            updated.trimExpiresAt = nil
            updated.restoreNeedsTranscription = nil
        }
        let payload = try JSONEncoder().encode(updated)
        try db.execute(sql: "INSERT INTO ui_recordings(id,started_at,revision,payload) VALUES (?,?,?,?) ON CONFLICT(id) DO UPDATE SET revision=excluded.revision,payload=excluded.payload", arguments: [updated.id.uuidString, updated.startedAt.timeIntervalSince1970, updated.revision, payload])
        try db.execute(sql: "INSERT INTO ui_recording_versions VALUES (?,?,?)", arguments: [updated.id.uuidString, updated.revision, payload])
        try index(updated, db: db)
        try removeImageTexts(notIn: updated, db: db)
        try db.execute(sql: "UPDATE integration_sequence SET seq=seq+1")
        if updated.state != .recording {
            try db.execute(sql: "INSERT INTO export_outbox VALUES (?,?,?)", arguments: [updated.id.uuidString, updated.revision, payload])
        }
        return updated
    }
    static func index(_ recording: Recording, db: Database) throws {
        try db.execute(sql: "DELETE FROM recording_search WHERE recording_id=?", arguments: [recording.id.uuidString])
        for (artifact, text) in [("title", recording.title), ("notes", RecordingText.artifact(recording, "notes")), ("transcript", RecordingText.artifact(recording, "transcript")), ("summary", recording.summary ?? "")] {
            try db.execute(sql: "INSERT INTO recording_search(recording_id,artifact,text) VALUES (?,?,?)", arguments: [recording.id.uuidString, artifact, text])
        }
    }
    /// Deletes the row, its search entries and its pending publications, and queues its withdrawal, in one transaction,
    /// then the session's files (`SessionFiles`). The row goes first, so a file that cannot be removed never leaves a session
    /// without its audio: the report lists it, and `removeOrphanFiles` retries on next launch. Refuses a session that is
    /// still capturing.
    @discardableResult public func remove(_ id: UUID) throws -> RecordingRemoval {
        let removed: Recording? = try database.write { db in
            let item = try Data.fetchOne(db, sql: "SELECT payload FROM ui_recordings WHERE id=?", arguments: [id.uuidString])
                .map { try JSONDecoder().decode(Recording.self, from: $0) }
            if item?.state == .recording { throw StoreError.capturing }
            if let item {
                try db.execute(sql: "INSERT OR REPLACE INTO export_deletions VALUES (?,?)", arguments: [id.uuidString, item.revision + 1])
            }
            try db.execute(sql: "DELETE FROM ui_recordings WHERE id = ?", arguments: [id.uuidString])
            try db.execute(sql: "DELETE FROM recording_search WHERE recording_id=?", arguments: [id.uuidString])
            try db.execute(sql: "DELETE FROM export_outbox WHERE recording_id=?", arguments: [id.uuidString])
            try db.execute(sql: "UPDATE integration_sequence SET seq=seq+1")
            return item
        }
        let files = SessionFiles(audio: audio).remove(id: id, chunks: removed?.audioChunks ?? [], keeping: try all())
        return RecordingRemoval(removed: removed, files: files)
    }
    /// Marks the audio of session `id` erased at `now`, commits it, then removes its audio files (`SessionFiles.removeAudio`).
    /// The commit goes first, so a file that cannot be removed never leaves a session that claims audio it lost: the report
    /// lists it and the launch sweep (`removeOrphanFiles`) retries it. Returns nil, changing nothing, while a helper job holds
    /// `pipeline.lock` (it may be reading that audio) or a capture holds `capture.lock` (a resume writes into the session's
    /// folder before its row says it records). The row is read once both are held. Refuses a session that is still
    /// capturing; a session already erased only has its leftover files removed.
    public func eraseAudio(_ id: UUID, now: Date) throws -> AudioErasure? {
        let lock = open(directory.appendingPathComponent("pipeline.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw StoreError.invalidPath }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return nil }
        defer { flock(lock, LOCK_UN) }
        let capture = open(audio.captureLockFile.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard capture >= 0 else { throw StoreError.invalidPath }
        defer { close(capture) }
        guard flock(capture, LOCK_EX | LOCK_NB) == 0 else { return nil }
        defer { flock(capture, LOCK_UN) }
        let item = try database.write { db -> Recording in
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM ui_recordings WHERE id=?", arguments: [id.uuidString]) else { throw StoreError.notFound }
            var item = try JSONDecoder().decode(Recording.self, from: data)
            guard item.state != .recording else { throw StoreError.capturing }
            if let data = try Data.fetchOne(db, sql: "SELECT discarded FROM recording_trim WHERE recording_id=?", arguments: [id.uuidString]) {
                let retired = try JSONDecoder().decode([AudioChunk].self, from: data)
                try SessionFiles(audio: audio).removeTrimCaches(id: id, chunks: retired + item.audioChunks)
                try db.execute(sql: "DELETE FROM recording_trim WHERE recording_id=?", arguments: [id.uuidString])
            }
            guard item.audioErasedAt == nil else { return item }
            item.audioErasedAt = now
            item.trimExpiresAt = nil
            item.restoreNeedsTranscription = nil
            item.missingTranscriptRanges = nil
            return try Self.persist(item, db: db)
        }
        let files = SessionFiles(audio: audio).removeAudio(id: id, chunks: item.audioChunks, keeping: try all())
        return AudioErasure(recording: item, files: files)
    }
    /// Removes files left by sessions deleted earlier (before deletion removed files, or after a failed removal).
    /// Returns nil without touching anything while a helper job holds `pipeline.lock`. It never takes `capture.lock`, so a
    /// capture can start at any time: `SessionFiles.removeOrphans` keeps recently written folders instead. The file work runs
    /// off the actor, so store calls are not held up while it deletes.
    @concurrent public nonisolated func removeOrphanFiles(now: Date = .now) async throws -> SessionFiles.Report? {
        let lock = open(directory.appendingPathComponent("pipeline.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw StoreError.invalidPath }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return nil }
        defer { flock(lock, LOCK_UN) }
        let live = try await all()
        let protected = try await database.read { db in
            let manifests = try Data.fetchAll(db, sql: "SELECT discarded FROM recording_trim")
            return try Set(manifests.flatMap { try JSONDecoder().decode([AudioChunk].self, from: $0).map(\.relativePath) })
        }
        return SessionFiles(audio: audio).removeOrphans(keeping: live, now: now, protectedTrimPaths: protected)
    }
    public func recoverInterrupted() throws -> Int {
        let lock = open(audio.captureLockFile.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw StoreError.invalidPath }
        defer { close(lock) }
        // A second app must never recover files that the first app is still writing.
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return 0 }
        defer { flock(lock, LOCK_UN) }
        let interrupted = try all().filter { $0.state == .recording }
        for var item in interrupted {
            item.state = .interrupted
            item.audioChunks = AudioRecovery.merge(stored: item.audioChunks, recovered: try AudioRecovery.recover(in: directory, recordingID: item.id, firstSequence: item.recoveryFirstSequence ?? 0))
            item.duration = max(item.duration, item.audioChunks.map { $0.start + $0.duration }.max() ?? 0)
            _ = try save(item)
        }
        return interrupted.count
    }
    public func versions(for id: UUID) throws -> [Recording] {
        try database.read { db in
            try Data.fetchAll(db, sql: "SELECT payload FROM ui_recording_versions WHERE recording_id=? ORDER BY revision", arguments: [id.uuidString])
                .map { try JSONDecoder().decode(Recording.self, from: $0) }
        }
    }
    /// Outcome of attempting to re-encode one stored audio chunk from Linear PCM to 16-bit FLAC.
    public enum AudioCompactionOutcome: Equatable, Sendable {
        /// Re-encoded now, or found already compressed: either way the chunk needs no further attempt.
        case compacted, alreadyCompact
        /// Not done this time (cancelled, no longer owned, failed); a later pass may try again.
        case skipped
        /// Another process holds `pipeline.lock`.
        case busy
    }

    /// Re-encodes one sealed Linear PCM chunk of `sessionID` as 16-bit FLAC in place.
    /// Already-compressed chunks return `.alreadyCompact` without taking `pipeline.lock`. Returns `.busy`
    /// without waiting when a helper job or erasure holds `pipeline.lock`. Runs off the actor.
    @concurrent public nonisolated func compactAudioChunk(_ chunk: AudioChunk, of sessionID: UUID) async -> AudioCompactionOutcome {
        guard chunk.relativePath.hasPrefix(DataDirectoryAudio.relativeFolder(for: sessionID) + "/"),
              let url = try? audio.url(for: chunk), let compactable = try? AudioEncoding.isCompactablePCM(url) else { return .skipped }
        guard compactable else { return .alreadyCompact }
        if Task.isCancelled { return .skipped }
        let lock = open(directory.appendingPathComponent("pipeline.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return .skipped }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return .busy }
        defer { flock(lock, LOCK_UN) }
        if Task.isCancelled { return .skipped }
        let stillOwned: Bool = (try? await database.read { db in
            guard let data = try Data.fetchOne(db, sql: "SELECT payload FROM ui_recordings WHERE id=?", arguments: [sessionID.uuidString]),
                  let item = try? JSONDecoder().decode(Recording.self, from: data) else { return false }
            return item.state != .recording && item.hasAudio && item.audioChunks.contains { $0.relativePath == chunk.relativePath }
        }) ?? false
        guard stillOwned else { return .skipped }
        return ((try? AudioEncoding.compactIfPCM(at: url)) == true) ? .compacted : .skipped
    }

    /// The audio under this store's directory, for code that only needs audio paths.
    public nonisolated var audio: DataDirectoryAudio { DataDirectoryAudio(directory: directory) }
}
