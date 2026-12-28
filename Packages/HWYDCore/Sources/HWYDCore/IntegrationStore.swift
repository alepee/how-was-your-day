import Foundation
import GRDB

public struct IntegrationError: LocalizedError, Sendable {
    public var code: String
    public init(_ code: String) { self.code = code }
    public var errorDescription: String? { code }
}
public struct SearchHit: Sendable {
    /// `artifact` of a match in the text read in a note image.
    static let imageText = "image_text"
    public var recordingID: UUID
    public var artifact: String
    public var snippet: String
    public var rank: Double
}
/// Settings shared by the app, `hwyd-mcp` and the export publisher, stored in SQLite so that a
/// helper reads them without the app. Their keys are declared here only.
enum IntegrationSetting: String {
    /// Folder where saved sessions are published; empty or missing means no publication.
    case exportDirectory = "export_directory"

    static func value(_ key: Self, in db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT value FROM integration_settings WHERE key=?", arguments: [key.rawValue])
    }
}
extension SessionStore {
    private func setting(_ key: IntegrationSetting) throws -> String? {
        try database.read { try IntegrationSetting.value(key, in: $0) }
    }
    private func setSetting(_ key: IntegrationSetting, value: String) throws {
        try database.write { try $0.execute(sql: "INSERT INTO integration_settings VALUES (?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", arguments: [key.rawValue, value]) }
    }
    /// The publication folder, nil when none is chosen.
    public func exportDirectory() throws -> URL? {
        guard let path = try setting(.exportDirectory), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    public func setExportDirectory(_ directory: URL) throws { try setSetting(.exportDirectory, value: directory.path) }
    public func sequence() throws -> Int { try database.read { try Int.fetchOne($0, sql: "SELECT seq FROM integration_sequence") ?? 0 } }
    public func recording(_ id: UUID) throws -> Recording { try recording(id, revision: nil) }
    /// The session at `revision`, from its history, or the current one when `revision` is nil.
    public func recording(_ id: UUID, revision: Int?) throws -> Recording {
        try database.read { db in
            let data: Data?
            if let revision { data = try Data.fetchOne(db, sql: "SELECT payload FROM ui_recording_versions WHERE recording_id=? AND revision=?", arguments: [id.uuidString, revision]) }
            else { data = try Data.fetchOne(db, sql: "SELECT payload FROM ui_recordings WHERE id=?", arguments: [id.uuidString]) }
            guard let data else { throw IntegrationError("NOT_FOUND") }
            return try JSONDecoder().decode(Recording.self, from: data)
        }
    }
    /// Matches in the title, notes, transcript and summary of the sessions, and in the text read in their note images.
    public func search(_ query: String) throws -> [SearchHit] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        guard !tokens.isEmpty, query.count <= 500 else { throw IntegrationError("INVALID_ARGUMENTS") }
        let match = tokens.joined(separator: " AND ")
        return try database.read { db in
            let hits = try Row.fetchAll(db, sql: "SELECT recording_id,artifact,snippet(recording_search,2,'','', '…',32) AS excerpt,bm25(recording_search) AS rank FROM recording_search WHERE recording_search MATCH ? ORDER BY rank,recording_id,artifact", arguments: [match]).compactMap { row -> SearchHit? in
                guard let id = UUID(uuidString: row["recording_id"]) else { return nil }
                return SearchHit(recordingID: id, artifact: row["artifact"], snippet: row["excerpt"], rank: row["rank"])
            }
            return try (hits + Self.searchImageTexts(match, db: db))
                .sorted { ($0.rank, $0.recordingID.uuidString, $0.artifact) < ($1.rank, $1.recordingID.uuidString, $1.artifact) }
        }
    }
    /// The export outbox: withdrawals of deleted sessions, then committed revisions in commit order.
    /// Publication itself is the `ExportPublisher`'s.
    public func pendingExports() throws -> [ExportOutboxEntry] {
        try database.read { db in
            let withdrawals = try Row.fetchAll(db, sql: "SELECT recording_id,revision FROM export_deletions ORDER BY recording_id").compactMap { row -> ExportOutboxEntry? in
                UUID(uuidString: row["recording_id"]).map { .withdraw(id: $0, revision: row["revision"]) }
            }
            let revisions = try Data.fetchAll(db, sql: "SELECT payload FROM export_outbox ORDER BY recording_id,revision")
                .map { ExportOutboxEntry.publish(try JSONDecoder().decode(Recording.self, from: $0)) }
            return withdrawals + revisions
        }
    }
    public func acknowledgeExport(_ entry: ExportOutboxEntry) throws {
        try database.write { db in
            switch entry {
            case .withdraw(let id, _): try db.execute(sql: "DELETE FROM export_deletions WHERE recording_id=?", arguments: [id.uuidString])
            case .publish(let item): try db.execute(sql: "DELETE FROM export_outbox WHERE recording_id=? AND revision=?", arguments: [item.id.uuidString, item.revision])
            }
        }
    }
}
