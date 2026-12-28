import Foundation
import GRDB

/// The text read in the note images, in a table of its own (`ui_v006_note_image_text`): it never
/// enters the session payload, so neither the revision, the history, the exports nor the summary's
/// input hash see it. Foreign key and triggers remove a text and its search entry with its session;
/// `persist` removes it with its image.
extension SessionStore: NoteImageTextStore {
    static func createImageTexts(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE note_image_text (
                id INTEGER PRIMARY KEY,
                image_id TEXT NOT NULL UNIQUE,
                recording_id TEXT NOT NULL REFERENCES ui_recordings(id) ON DELETE CASCADE,
                state TEXT NOT NULL CHECK(state IN ('pending','text','empty','failed')),
                attempts INTEGER NOT NULL,
                text TEXT NOT NULL DEFAULT ''
            );
            CREATE INDEX note_image_text_recording ON note_image_text(recording_id);
            CREATE VIRTUAL TABLE note_image_search USING fts5(text, content='note_image_text', content_rowid='id', tokenize='unicode61 remove_diacritics 2');
            CREATE TRIGGER note_image_text_inserted AFTER INSERT ON note_image_text BEGIN
                INSERT INTO note_image_search(rowid, text) VALUES (new.id, new.text);
            END;
            CREATE TRIGGER note_image_text_deleted AFTER DELETE ON note_image_text BEGIN
                INSERT INTO note_image_search(note_image_search, rowid, text) VALUES ('delete', old.id, old.text);
            END;
            CREATE TRIGGER note_image_text_updated AFTER UPDATE OF text ON note_image_text BEGIN
                INSERT INTO note_image_search(note_image_search, rowid, text) VALUES ('delete', old.id, old.text);
                INSERT INTO note_image_search(rowid, text) VALUES (new.id, new.text);
            END;
            """)
    }

    /// Forgets the texts of the images `recording` no longer holds, in the transaction that saves it.
    static func removeImageTexts(notIn recording: Recording, db: Database) throws {
        let held = recording.noteEntries.compactMap(\.image?.id.uuidString)
        try db.execute(sql: "DELETE FROM note_image_text WHERE recording_id=? AND image_id NOT IN (\(databaseQuestionMarks(count: held.count)))",
                       arguments: StatementArguments([recording.id.uuidString] + held))
    }

    public func imageReadings(keeping images: Set<UUID>) throws -> [UUID: NoteImageReading] {
        var readings: [UUID: NoteImageReading] = [:], left: [String] = []
        for row in try database.read({ try Row.fetchAll($0, sql: "SELECT image_id, state, attempts, text FROM note_image_text") }) {
            // Left by a version of the app that does not know this table.
            guard let id = UUID(uuidString: row["image_id"]), images.contains(id) else { left.append(row["image_id"]); continue }
            switch row["state"] as String {
            case "text": readings[id] = .text(row["text"])
            case "empty": readings[id] = .noText
            default: if row["attempts"] as Int >= NoteImageText.maximumAttempts { readings[id] = .failed }
            }
        }
        if !left.isEmpty {
            try database.write { db in
                for id in left { try db.execute(sql: "DELETE FROM note_image_text WHERE image_id=?", arguments: [id]) }
            }
        }
        return readings
    }

    public func beginReading(_ image: UUID, in session: UUID) throws -> Bool {
        try database.write { db in
            guard let payload = try Data.fetchOne(db, sql: "SELECT payload FROM ui_recordings WHERE id=?", arguments: [session.uuidString]),
                  try JSONDecoder().decode(Recording.self, from: payload).noteEntries.contains(where: { $0.image?.id == image }) else { return false }
            try db.execute(sql: """
                INSERT INTO note_image_text(image_id, recording_id, state, attempts) VALUES (?,?,'pending',1)
                ON CONFLICT(image_id) DO UPDATE SET attempts=attempts+1 WHERE state='pending' AND attempts<?
                """, arguments: [image.uuidString, session.uuidString, NoteImageText.maximumAttempts])
            return db.changesCount > 0
        }
    }

    public func finishReading(_ image: UUID, as outcome: ImageTextOutcome) throws -> Bool {
        try database.write { db in
            let id = image.uuidString
            switch outcome {
            case .text(let text):
                try db.execute(sql: "UPDATE note_image_text SET state='text', text=? WHERE image_id=?", arguments: [text, id])
                let kept = db.changesCount > 0
                // What MCP answers changed: its cursors must not go on over it.
                if kept { try db.execute(sql: "UPDATE integration_sequence SET seq=seq+1") }
                return kept
            case .noText: try db.execute(sql: "UPDATE note_image_text SET state='empty' WHERE image_id=?", arguments: [id])
            case .failed:
                try db.execute(sql: "UPDATE note_image_text SET state=CASE WHEN attempts>=? THEN 'failed' ELSE 'pending' END WHERE image_id=?",
                               arguments: [NoteImageText.maximumAttempts, id])
            case .unavailable: try db.execute(sql: "UPDATE note_image_text SET attempts=MAX(0,attempts-1) WHERE image_id=?", arguments: [id])
            }
            return db.changesCount > 0
        }
    }

    /// The texts read in the images of a session, by image.
    public func imageTexts(in session: UUID) throws -> [UUID: String] {
        try database.read { db in
            var texts: [UUID: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT image_id, text FROM note_image_text WHERE recording_id=? AND state='text'", arguments: [session.uuidString]) {
                if let id = UUID(uuidString: row["image_id"]) { texts[id] = row["text"] }
            }
            return texts
        }
    }

    /// The best match among the images of each session, for `match`, an FTS5 expression.
    static func searchImageTexts(_ match: String, db: Database) throws -> [SearchHit] {
        var found = Set<UUID>()
        return try Row.fetchAll(db, sql: """
            SELECT t.recording_id, snippet(note_image_search,0,'','','…',32) AS excerpt, bm25(note_image_search) AS rank
            FROM note_image_search JOIN note_image_text t ON t.id=note_image_search.rowid
            WHERE note_image_search MATCH ? ORDER BY rank, t.recording_id, t.image_id
            """, arguments: [match]).compactMap { row in
            guard let id = UUID(uuidString: row["recording_id"]), found.insert(id).inserted else { return nil }
            return SearchHit(recordingID: id, artifact: SearchHit.imageText, snippet: row["excerpt"], rank: row["rank"])
        }
    }
}
