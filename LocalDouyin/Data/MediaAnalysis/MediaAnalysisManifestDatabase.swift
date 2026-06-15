import Foundation
import SQLite3

struct MediaAnalysisManifestRow: Equatable {
    let mediaItemID: String
    let analyzerKind: AnalyzerKind
    let fingerprint: MediaFingerprint
    let schemaVersion: Int
    let preferencesHash: String
    let blobPath: String
    let byteSize: Int64
    let lastAccess: Date
}

/// SQLite manifest：`Caches/MediaAnalysis/manifest.sqlite`
final class MediaAnalysisManifestDatabase {
    static let shared = MediaAnalysisManifestDatabase()

    private let queue = DispatchQueue(label: "com.localdouyin.media-analysis.manifest", qos: .utility)
    private var db: OpaquePointer?

    private init() {
        queue.sync {
            try? openDatabase()
            try? createTablesIfNeeded()
        }
    }

    func upsert(_ row: MediaAnalysisManifestRow) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            guard let fingerprintJSON = try? JSONEncoder().encode(row.fingerprint),
                  let fingerprintString = String(data: fingerprintJSON, encoding: .utf8) else { return }

            let sql = """
            INSERT INTO media_analysis (
                media_item_id, analyzer_kind, fingerprint_json, schema_version,
                preferences_hash, blob_path, byte_size, last_access
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(media_item_id, analyzer_kind) DO UPDATE SET
                fingerprint_json = excluded.fingerprint_json,
                schema_version = excluded.schema_version,
                preferences_hash = excluded.preferences_hash,
                blob_path = excluded.blob_path,
                byte_size = excluded.byte_size,
                last_access = excluded.last_access;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_text(statement, 1, row.mediaItemID, -1, Self.transient)
            sqlite3_bind_text(statement, 2, row.analyzerKind.rawValue, -1, Self.transient)
            sqlite3_bind_text(statement, 3, fingerprintString, -1, Self.transient)
            sqlite3_bind_int(statement, 4, Int32(row.schemaVersion))
            sqlite3_bind_text(statement, 5, row.preferencesHash, -1, Self.transient)
            sqlite3_bind_text(statement, 6, row.blobPath, -1, Self.transient)
            sqlite3_bind_int64(statement, 7, row.byteSize)
            sqlite3_bind_double(statement, 8, row.lastAccess.timeIntervalSince1970)
            sqlite3_step(statement)
        }
    }

    func row(mediaItemID: String, kind: AnalyzerKind) -> MediaAnalysisManifestRow? {
        queue.sync {
            guard let db else { return nil }
            let sql = """
            SELECT fingerprint_json, schema_version, preferences_hash, blob_path, byte_size, last_access
            FROM media_analysis WHERE media_item_id = ? AND analyzer_kind = ? LIMIT 1;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, mediaItemID, -1, Self.transient)
            sqlite3_bind_text(statement, 2, kind.rawValue, -1, Self.transient)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }

            guard let fingerprintCString = sqlite3_column_text(statement, 0),
                  let fingerprintData = String(cString: fingerprintCString).data(using: .utf8),
                  let fingerprint = try? JSONDecoder().decode(MediaFingerprint.self, from: fingerprintData),
                  let preferencesCString = sqlite3_column_text(statement, 2),
                  let blobCString = sqlite3_column_text(statement, 3) else { return nil }

            return MediaAnalysisManifestRow(
                mediaItemID: mediaItemID,
                analyzerKind: kind,
                fingerprint: fingerprint,
                schemaVersion: Int(sqlite3_column_int(statement, 1)),
                preferencesHash: String(cString: preferencesCString),
                blobPath: String(cString: blobCString),
                byteSize: sqlite3_column_int64(statement, 4),
                lastAccess: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5))
            )
        }
    }

    func remove(mediaItemID: String, kind: AnalyzerKind? = nil) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            if let kind {
                let sql = "DELETE FROM media_analysis WHERE media_item_id = ? AND analyzer_kind = ?;"
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_text(statement, 1, mediaItemID, -1, Self.transient)
                sqlite3_bind_text(statement, 2, kind.rawValue, -1, Self.transient)
                sqlite3_step(statement)
            } else {
                let sql = "DELETE FROM media_analysis WHERE media_item_id = ?;"
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_text(statement, 1, mediaItemID, -1, Self.transient)
                sqlite3_step(statement)
            }
        }
    }

    func prune(validIDs: Set<String>) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = "SELECT media_item_id, analyzer_kind, blob_path FROM media_analysis;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }

            var stale: [(String, String, String)] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let idCString = sqlite3_column_text(statement, 0),
                      let kindCString = sqlite3_column_text(statement, 1),
                      let blobCString = sqlite3_column_text(statement, 2) else { continue }
                let id = String(cString: idCString)
                if !validIDs.contains(id) {
                    stale.append((id, String(cString: kindCString), String(cString: blobCString)))
                }
            }

            for entry in stale {
                self.deleteRow(mediaItemID: entry.0, kindRaw: entry.1)
                self.deleteBlob(relativePath: entry.2)
            }
        }
    }

    func byteSizeByKind() -> [AnalyzerKind: Int64] {
        queue.sync {
            guard let db else { return [:] }
            let sql = "SELECT analyzer_kind, SUM(byte_size) FROM media_analysis GROUP BY analyzer_kind;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [:] }
            defer { sqlite3_finalize(statement) }

            var result: [AnalyzerKind: Int64] = [:]
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let kindCString = sqlite3_column_text(statement, 0),
                      let kind = AnalyzerKind(rawValue: String(cString: kindCString)) else { continue }
                result[kind] = sqlite3_column_int64(statement, 1)
            }
            return result
        }
    }

    func clear(kind: AnalyzerKind?) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            if let kind {
                let paths = self.allBlobPaths(kind: kind)
                for path in paths { self.deleteBlob(relativePath: path) }
                let sql = "DELETE FROM media_analysis WHERE analyzer_kind = ?;"
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_text(statement, 1, kind.rawValue, -1, Self.transient)
                sqlite3_step(statement)
            } else {
                for kind in AnalyzerKind.allCases {
                    let paths = self.allBlobPaths(kind: kind)
                    for path in paths { self.deleteBlob(relativePath: path) }
                }
                sqlite3_exec(db, "DELETE FROM media_analysis;", nil, nil, nil)
            }
        }
    }

    private func allBlobPaths(kind: AnalyzerKind) -> [String] {
        guard let db else { return [] }
        let sql = "SELECT blob_path FROM media_analysis WHERE analyzer_kind = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, kind.rawValue, -1, Self.transient)
        var paths: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let blobCString = sqlite3_column_text(statement, 0) {
                paths.append(String(cString: blobCString))
            }
        }
        return paths
    }

    private func deleteRow(mediaItemID: String, kindRaw: String) {
        guard let db else { return }
        let sql = "DELETE FROM media_analysis WHERE media_item_id = ? AND analyzer_kind = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, mediaItemID, -1, Self.transient)
        sqlite3_bind_text(statement, 2, kindRaw, -1, Self.transient)
        sqlite3_step(statement)
    }

    private func deleteBlob(relativePath: String) {
        let url = MediaAnalysisBlobPath.rootURL().appendingPathComponent(relativePath)
        try? FileManager.default.removeItem(at: url)
    }

    private func openDatabase() throws {
        let directory = MediaAnalysisBlobPath.rootURL()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dbURL = directory.appendingPathComponent("manifest.sqlite")
        if sqlite3_open(dbURL.path, &db) != SQLITE_OK {
            throw NSError(domain: "MediaAnalysisManifestDatabase", code: 1)
        }
    }

    private func createTablesIfNeeded() throws {
        guard let db else { return }
        let sql = """
        CREATE TABLE IF NOT EXISTS media_analysis (
            media_item_id TEXT NOT NULL,
            analyzer_kind TEXT NOT NULL,
            fingerprint_json TEXT NOT NULL,
            schema_version INTEGER NOT NULL,
            preferences_hash TEXT NOT NULL,
            blob_path TEXT NOT NULL,
            byte_size INTEGER NOT NULL DEFAULT 0,
            last_access REAL NOT NULL,
            PRIMARY KEY (media_item_id, analyzer_kind)
        );
        """
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            throw NSError(domain: "MediaAnalysisManifestDatabase", code: 2)
        }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}
