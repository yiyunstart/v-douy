import Foundation
import SQLite3

struct PlaybackCacheManifestRow: Equatable {
    let mediaItemID: String
    let fingerprint: MediaFingerprint
    let hasThumbnail: Bool
    let hasAudioAnalysis: Bool
    let hasProxy: Bool
    let lastAccess: Date
    let playCount: Int
    let priorityScore: Double
}

/// `Caches/PlaybackCache/manifest.sqlite`
final class PlaybackCacheManifestDatabase {
    static let shared = PlaybackCacheManifestDatabase()

    private let queue = DispatchQueue(label: "com.localdouyin.playback-cache.manifest", qos: .utility)
    private var db: OpaquePointer?

    private init() {
        queue.sync {
            try? openDatabase()
            try? createTablesIfNeeded()
        }
    }

    func upsert(_ row: PlaybackCacheManifestRow) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            guard let fingerprintJSON = try? JSONEncoder().encode(row.fingerprint),
                  let fingerprintString = String(data: fingerprintJSON, encoding: .utf8) else { return }

            let sql = """
            INSERT INTO playback_cache (
                media_item_id, fingerprint_json, has_thumbnail, has_audio_analysis, has_proxy,
                last_access, play_count, priority_score
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(media_item_id) DO UPDATE SET
                fingerprint_json = excluded.fingerprint_json,
                has_thumbnail = excluded.has_thumbnail,
                has_audio_analysis = excluded.has_audio_analysis,
                has_proxy = excluded.has_proxy,
                last_access = excluded.last_access,
                play_count = excluded.play_count,
                priority_score = excluded.priority_score;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }

            sqlite3_bind_text(statement, 1, row.mediaItemID, -1, Self.transient)
            sqlite3_bind_text(statement, 2, fingerprintString, -1, Self.transient)
            sqlite3_bind_int(statement, 3, row.hasThumbnail ? 1 : 0)
            sqlite3_bind_int(statement, 4, row.hasAudioAnalysis ? 1 : 0)
            sqlite3_bind_int(statement, 5, row.hasProxy ? 1 : 0)
            sqlite3_bind_double(statement, 6, row.lastAccess.timeIntervalSince1970)
            sqlite3_bind_int(statement, 7, Int32(row.playCount))
            sqlite3_bind_double(statement, 8, row.priorityScore)
            sqlite3_step(statement)
        }
    }

    func row(mediaItemID: String) -> PlaybackCacheManifestRow? {
        queue.sync {
            guard let db else { return nil }
            let sql = """
            SELECT fingerprint_json, has_thumbnail, has_audio_analysis, has_proxy,
                   last_access, play_count, priority_score
            FROM playback_cache WHERE media_item_id = ? LIMIT 1;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, mediaItemID, -1, Self.transient)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }

            guard let fingerprintCString = sqlite3_column_text(statement, 0),
                  let fingerprintData = String(cString: fingerprintCString).data(using: .utf8),
                  let fingerprint = try? JSONDecoder().decode(MediaFingerprint.self, from: fingerprintData) else {
                return nil
            }

            return PlaybackCacheManifestRow(
                mediaItemID: mediaItemID,
                fingerprint: fingerprint,
                hasThumbnail: sqlite3_column_int(statement, 1) != 0,
                hasAudioAnalysis: sqlite3_column_int(statement, 2) != 0,
                hasProxy: sqlite3_column_int(statement, 3) != 0,
                lastAccess: Date(timeIntervalSince1970: sqlite3_column_double(statement, 4)),
                playCount: Int(sqlite3_column_int(statement, 5)),
                priorityScore: sqlite3_column_double(statement, 6)
            )
        }
    }

    func topPriority(limit: Int) -> [String] {
        queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT media_item_id FROM playback_cache
            ORDER BY priority_score DESC, last_access DESC LIMIT ?;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int(statement, 1, Int32(max(1, limit)))

            var ids: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                if let cString = sqlite3_column_text(statement, 0) {
                    ids.append(String(cString: cString))
                }
            }
            return ids
        }
    }

    func remove(mediaItemID: String) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = "DELETE FROM playback_cache WHERE media_item_id = ?;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, mediaItemID, -1, Self.transient)
            sqlite3_step(statement)
        }
    }

    func prune(validIDs: Set<String>) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = "SELECT media_item_id FROM playback_cache;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(statement) }

            var stale: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                if let cString = sqlite3_column_text(statement, 0) {
                    let id = String(cString: cString)
                    if !validIDs.contains(id) { stale.append(id) }
                }
            }

            for id in stale {
                self.deleteRow(mediaItemID: id)
            }
        }
    }

    func clear() {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            sqlite3_exec(db, "DELETE FROM playback_cache;", nil, nil, nil)
        }
    }

    private func deleteRow(mediaItemID: String) {
        guard let db else { return }
        let sql = "DELETE FROM playback_cache WHERE media_item_id = ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, mediaItemID, -1, Self.transient)
        sqlite3_step(statement)
    }

    private func openDatabase() throws {
        let directory = PlaybackCachePaths.rootURL()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dbURL = directory.appendingPathComponent("manifest.sqlite")
        if sqlite3_open(dbURL.path, &db) != SQLITE_OK {
            throw NSError(domain: "PlaybackCacheManifestDatabase", code: 1)
        }
    }

    private func createTablesIfNeeded() throws {
        guard let db else { return }
        let sql = """
        CREATE TABLE IF NOT EXISTS playback_cache (
            media_item_id TEXT PRIMARY KEY,
            fingerprint_json TEXT NOT NULL,
            has_thumbnail INTEGER NOT NULL DEFAULT 0,
            has_audio_analysis INTEGER NOT NULL DEFAULT 0,
            has_proxy INTEGER NOT NULL DEFAULT 0,
            last_access REAL NOT NULL,
            play_count INTEGER NOT NULL DEFAULT 0,
            priority_score REAL NOT NULL DEFAULT 0
        );
        """
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            throw NSError(domain: "PlaybackCacheManifestDatabase", code: 2)
        }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}

enum PlaybackCachePaths {
    static let rootDirectoryName = "PlaybackCache"

    static func rootURL() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(rootDirectoryName, isDirectory: true)
    }

    static func hintsDirectory() -> URL {
        rootURL().appendingPathComponent("hints", isDirectory: true)
    }

    static func proxiesDirectory() -> URL {
        rootURL().appendingPathComponent("proxies", isDirectory: true)
    }

    static func sessionURL() -> URL {
        rootURL().appendingPathComponent("session.json")
    }

    static func hintURL(for mediaItemID: String) -> URL {
        let hashed = MediaAnalysisBlobPath.hashedFileName(for: mediaItemID)
        return hintsDirectory().appendingPathComponent(hashed + ".json")
    }

    static func proxyURL(fingerprintHash: String) -> URL {
        proxiesDirectory().appendingPathComponent(fingerprintHash + ".mp4")
    }
}
