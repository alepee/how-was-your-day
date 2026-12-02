import XCTest
@testable import HWYDCore

/// The integration settings shared with `hwyd-mcp` live in SQLite under their historical keys.
final class IntegrationSettingsTests: XCTestCase {
    func testTypedAccessorsReadTheExistingRows() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("hwyd-settings-\(UUID())")
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = try SessionStore(directory: path)
        var export = try await store.exportDirectory()
        XCTAssertNil(export)
        try await store.database.write { db in
            try db.execute(sql: "INSERT INTO integration_settings VALUES ('export_directory','/tmp/hwyd-export')")
        }
        export = try await store.exportDirectory()
        XCTAssertEqual(export?.path, "/tmp/hwyd-export")
        try await store.setExportDirectory(path)
        let raw = try await store.database.read { try String.fetchAll($0, sql: "SELECT value FROM integration_settings ORDER BY key") }
        XCTAssertEqual(raw, [path.path])
    }

    /// MCP clients only read: the migration drops what let them write.
    func testMigrationRemovesTheMCPWritePath() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("hwyd-settings-\(UUID())")
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: path) }
        // A store as an earlier version left it: the write path still there, v004 not applied.
        let earlier = try SessionStore(directory: path)
        try await earlier.database.write { db in
            try db.execute(sql: """
                CREATE TABLE mutation_receipts(id TEXT PRIMARY KEY NOT NULL, fingerprint TEXT NOT NULL, payload BLOB NOT NULL);
                INSERT INTO integration_settings VALUES ('mcp_writes_enabled','true');
                DELETE FROM grdb_migrations WHERE identifier='ui_v004_read_only_mcp';
                """)
        }
        let store = try SessionStore(directory: path)
        let state = try await store.database.read { db in
            (try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE name='mutation_receipts'"),
             try String.fetchAll(db, sql: "SELECT key FROM integration_settings"))
        }
        XCTAssertEqual(state.0, [])
        XCTAssertEqual(state.1, [])
    }
}
