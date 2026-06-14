import Foundation
import SQLite3

enum PersonLibraryDatabaseError: LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case executionFailed(String)
    case migrationFailed(String)
    case notFound

    var errorDescription: String? {
        switch self {
        case .openFailed(let message): return "无法打开人员库数据库：\(message)"
        case .prepareFailed(let message): return "数据库语句准备失败：\(message)"
        case .executionFailed(let message): return "数据库操作失败：\(message)"
        case .migrationFailed(let message): return "数据库迁移失败：\(message)"
        case .notFound: return "记录不存在。"
        }
    }
}

enum PersonLibraryDatabaseSchema {
    /// PRAGMA user_version；递增时运行 migrateIfNeeded。
    static let currentUserVersion = 3
}

/// SQLite3 持久化层；所有访问经串行队列保证线程安全。
final class PersonLibraryDatabase {
    private let queue = DispatchQueue(label: "com.qitengfei.LocalDouyin.person-library.db", qos: .utility)
    private let queueKey = DispatchSpecificKey<UInt8>()
    private var db: OpaquePointer?

    private(set) var lastBootstrapError: PersonLibraryDatabaseError?

    init() {
        queue.setSpecific(key: queueKey, value: 1)
        queue.sync {
            do {
                try openDatabase()
                try createTablesIfNeeded()
                try migrateIfNeeded()
                lastBootstrapError = nil
            } catch let error as PersonLibraryDatabaseError {
                lastBootstrapError = error
                PersonLibraryDiagnostics.recordDatabaseFailure(error)
            } catch {
                let wrapped = PersonLibraryDatabaseError.openFailed(error.localizedDescription)
                lastBootstrapError = wrapped
                PersonLibraryDiagnostics.recordDatabaseFailure(wrapped)
            }
        }
    }

    var isReady: Bool {
        queue.sync { db != nil && lastBootstrapError == nil }
    }

    deinit {
        queue.sync {
            if db != nil {
                sqlite3_close(db)
                db = nil
            }
        }
    }

    // MARK: - Person CRUD

    func insertPerson(_ person: Person) throws {
        try queueSync {
            let sql = """
            INSERT INTO persons (
                id, display_name, is_name_user_edited, avatar_face_id,
                centroid_embedding, centroid_schema_version, ai_profile_json, created_at, updated_at
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            let aiJSON = try Self.encodeAIProfile(person.aiProfile)
            try execute(
                sql: sql,
                bindings: [
                    .text(person.id.uuidString),
                    .textOptional(person.displayName),
                    .int(person.isNameUserEdited ? 1 : 0),
                    .textOptional(person.avatarFaceID?.uuidString),
                    .blob(person.centroidEmbedding),
                    .int(person.centroidSchemaVersion),
                    .textOptional(aiJSON),
                    .date(person.createdAt),
                    .date(person.updatedAt),
                ]
            )
        }
    }

    func updatePerson(_ person: Person) throws {
        try queueSync {
            let sql = """
            UPDATE persons
            SET display_name = ?, is_name_user_edited = ?, avatar_face_id = ?,
                centroid_embedding = ?, centroid_schema_version = ?, ai_profile_json = ?, updated_at = ?
            WHERE id = ?;
            """
            let aiJSON = try Self.encodeAIProfile(person.aiProfile)
            try execute(
                sql: sql,
                bindings: [
                    .textOptional(person.displayName),
                    .int(person.isNameUserEdited ? 1 : 0),
                    .textOptional(person.avatarFaceID?.uuidString),
                    .blob(person.centroidEmbedding),
                    .int(person.centroidSchemaVersion),
                    .textOptional(aiJSON),
                    .date(person.updatedAt),
                    .text(person.id.uuidString),
                ]
            )
        }
    }

    func resetAllPersonCentroids() throws {
        try queueSync {
            try execute(
                sql: """
                UPDATE persons
                SET centroid_embedding = X'', centroid_schema_version = 0, avatar_face_id = NULL, updated_at = ?;
                """,
                bindings: [.date(Date())]
            )
        }
    }

    func fetchPerson(id: UUID) throws -> Person? {
        try queueSync {
            let sql = """
            SELECT id, display_name, is_name_user_edited, avatar_face_id,
                   centroid_embedding, centroid_schema_version, ai_profile_json, created_at, updated_at
            FROM persons WHERE id = ?;
            """
            return try querySingle(sql, bindings: [.text(id.uuidString)]) { statement in
                try Self.decodePerson(statement)
            }
        }
    }

    func fetchAllPersons() throws -> [Person] {
        try queueSync {
            let sql = """
            SELECT id, display_name, is_name_user_edited, avatar_face_id,
                   centroid_embedding, centroid_schema_version, ai_profile_json, created_at, updated_at
            FROM persons ORDER BY updated_at DESC;
            """
            return try queryMany(sql, bindings: []) { statement in
                try Self.decodePerson(statement)
            }
        }
    }

    func deletePerson(id: UUID) throws {
        try queueSync {
            try execute(sql: "DELETE FROM persons WHERE id = ?;", bindings: [.text(id.uuidString)])
        }
    }

    func deleteAllPersons() throws {
        try queueSync {
            try execute(sql: "DELETE FROM persons;", bindings: [])
        }
    }

    // MARK: - FaceRecord CRUD

    func insertFaceRecord(_ record: FaceRecord) throws {
        try queueSync {
            let sql = """
            INSERT INTO face_records (
                id, person_id, media_item_id, timestamp, face_bounding_box,
                portrait_square_path, portrait_pixel_size, embedding, embedding_schema_version,
                quality_score, confirmation_status, is_avatar_locked, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            let boxJSON = try JSONEncoder().encode(record.faceBoundingBox)
            try execute(
                sql: sql,
                bindings: [
                    .text(record.id.uuidString),
                    .textOptional(record.personID?.uuidString),
                    .text(record.mediaItemID),
                    .double(record.timestamp),
                    .blob(boxJSON),
                    .text(record.portraitSquarePath),
                    .int(record.portraitPixelSize),
                    .blob(record.embedding),
                    .int(record.embeddingSchemaVersion),
                    .float(record.qualityScore),
                    .text(record.confirmationStatus.rawValue),
                    .int(record.isAvatarLocked ? 1 : 0),
                    .date(record.createdAt),
                ]
            )
        }
    }

    func updateFaceRecord(_ record: FaceRecord) throws {
        try queueSync {
            let sql = """
            UPDATE face_records
            SET person_id = ?, media_item_id = ?, timestamp = ?, face_bounding_box = ?,
                portrait_square_path = ?, portrait_pixel_size = ?, embedding = ?,
                embedding_schema_version = ?, quality_score = ?, confirmation_status = ?, is_avatar_locked = ?
            WHERE id = ?;
            """
            let boxJSON = try JSONEncoder().encode(record.faceBoundingBox)
            try execute(
                sql: sql,
                bindings: [
                    .textOptional(record.personID?.uuidString),
                    .text(record.mediaItemID),
                    .double(record.timestamp),
                    .blob(boxJSON),
                    .text(record.portraitSquarePath),
                    .int(record.portraitPixelSize),
                    .blob(record.embedding),
                    .int(record.embeddingSchemaVersion),
                    .float(record.qualityScore),
                    .text(record.confirmationStatus.rawValue),
                    .int(record.isAvatarLocked ? 1 : 0),
                    .text(record.id.uuidString),
                ]
            )
        }
    }

    func fetchFaceRecord(id: UUID) throws -> FaceRecord? {
        try queueSync {
            let sql = Self.faceRecordSelectSQL + " WHERE id = ?;"
            return try querySingle(sql, bindings: [.text(id.uuidString)]) { statement in
                try Self.decodeFaceRecord(statement)
            }
        }
    }

    func fetchFaceRecords(forPersonID personID: UUID) throws -> [FaceRecord] {
        try queueSync {
            let sql = Self.faceRecordSelectSQL + " WHERE person_id = ? ORDER BY quality_score DESC;"
            return try queryMany(sql, bindings: [.text(personID.uuidString)]) { statement in
                try Self.decodeFaceRecord(statement)
            }
        }
    }

    func fetchFaceRecords(forMediaItemID mediaItemID: String) throws -> [FaceRecord] {
        try queueSync {
            let sql = Self.faceRecordSelectSQL + " WHERE media_item_id = ? ORDER BY quality_score DESC;"
            return try queryMany(sql, bindings: [.text(mediaItemID)]) { statement in
                try Self.decodeFaceRecord(statement)
            }
        }
    }

    func fetchAllFaceRecords() throws -> [FaceRecord] {
        try queueSync {
            let sql = Self.faceRecordSelectSQL + " ORDER BY created_at DESC;"
            return try queryMany(sql, bindings: []) { statement in
                try Self.decodeFaceRecord(statement)
            }
        }
    }

    func deleteFaceRecord(id: UUID) throws {
        try queueSync {
            try execute(sql: "DELETE FROM face_records WHERE id = ?;", bindings: [.text(id.uuidString)])
        }
    }

    func deleteFaceRecords(forMediaItemID mediaItemID: String) throws -> [FaceRecord] {
        try queueSync {
            let records = try fetchFaceRecords(forMediaItemID: mediaItemID)
            try execute(
                sql: "DELETE FROM face_records WHERE media_item_id = ?;",
                bindings: [.text(mediaItemID)]
            )
            return records
        }
    }

    func reassignFaceRecords(from sourcePersonID: UUID, to targetPersonID: UUID) throws {
        try queueSync {
            try execute(
                sql: "UPDATE face_records SET person_id = ? WHERE person_id = ?;",
                bindings: [.text(targetPersonID.uuidString), .text(sourcePersonID.uuidString)]
            )
        }
    }

    func fetchPersonIDsWithProposedFaces() throws -> [UUID] {
        try queueSync {
            let sql = """
            SELECT DISTINCT person_id FROM face_records
            WHERE confirmation_status = 'proposed'
              AND person_id IS NOT NULL
              AND portrait_square_path != '';
            """
            return try queryMany(sql, bindings: []) { statement in
                UUID(uuidString: Self.stringColumn(statement, 0))!
            }
        }
    }

    func deleteEmptyPortraitProposedFaceRecords() throws -> Int {
        try queueSync {
            let sql = """
            DELETE FROM face_records
            WHERE confirmation_status = 'proposed' AND portrait_square_path = '';
            """
            return try executeWithChangeCount(sql: sql, bindings: [])
        }
    }

    func countProposedPortraitFaceRecords(forPersonID personID: UUID) throws -> Int {
        try queueSync {
            let sql = """
            SELECT COUNT(*) FROM face_records
            WHERE person_id = ? AND confirmation_status = 'proposed' AND portrait_square_path != '';
            """
            return try querySingle(sql, bindings: [.text(personID.uuidString)]) { statement in
                Int(sqlite3_column_int(statement, 0))
            } ?? 0
        }
    }

    func deleteMediaAppearances(forPersonID personID: UUID) throws {
        try queueSync {
            try execute(
                sql: "DELETE FROM media_appearances WHERE person_id = ?;",
                bindings: [.text(personID.uuidString)]
            )
        }
    }

    func deleteMediaAppearances(forMediaItemID mediaItemID: String) throws {
        try queueSync {
            try execute(
                sql: "DELETE FROM media_appearances WHERE media_item_id = ?;",
                bindings: [.text(mediaItemID)]
            )
        }
    }

    func deleteAllFaceRecords() throws {
        try queueSync {
            try execute(sql: "DELETE FROM face_records;", bindings: [])
        }
    }

    // MARK: - Media Appearances

    func upsertMediaAppearance(_ appearance: PersonMediaAppearance) throws {
        try queueSync {
            let sql = """
            INSERT INTO media_appearances (person_id, media_item_id, appearance_count, best_quality_score, updated_at)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(person_id, media_item_id) DO UPDATE SET
                appearance_count = excluded.appearance_count,
                best_quality_score = excluded.best_quality_score,
                updated_at = excluded.updated_at;
            """
            try execute(
                sql: sql,
                bindings: [
                    .text(appearance.personID.uuidString),
                    .text(appearance.mediaItemID),
                    .int(appearance.appearanceCount),
                    .float(appearance.bestQualityScore),
                    .date(appearance.updatedAt),
                ]
            )
        }
    }

    func fetchMediaAppearances(forMediaItemID mediaItemID: String) throws -> [PersonMediaAppearance] {
        try queueSync {
            let sql = """
            SELECT person_id, media_item_id, appearance_count, best_quality_score, updated_at
            FROM media_appearances WHERE media_item_id = ? ORDER BY best_quality_score DESC;
            """
            return try queryMany(sql, bindings: [.text(mediaItemID)]) { statement in
                try Self.decodeMediaAppearance(statement)
            }
        }
    }

    func fetchMediaAppearances(forPersonID personID: UUID) throws -> [PersonMediaAppearance] {
        try queueSync {
            let sql = """
            SELECT person_id, media_item_id, appearance_count, best_quality_score, updated_at
            FROM media_appearances WHERE person_id = ? ORDER BY updated_at DESC;
            """
            return try queryMany(sql, bindings: [.text(personID.uuidString)]) { statement in
                try Self.decodeMediaAppearance(statement)
            }
        }
    }

    func fetchMediaAppearance(personID: UUID, mediaItemID: String) throws -> PersonMediaAppearance? {
        try queueSync {
            let sql = """
            SELECT person_id, media_item_id, appearance_count, best_quality_score, updated_at
            FROM media_appearances WHERE person_id = ? AND media_item_id = ?;
            """
            return try querySingle(sql, bindings: [.text(personID.uuidString), .text(mediaItemID)]) { statement in
                try Self.decodeMediaAppearance(statement)
            }
        }
    }

    /// Feed 展示人员（单条 SQL，避免 N+1）。
    func fetchFeedPersons(forMediaItemID mediaItemID: String, includeProposed: Bool) throws -> [Person] {
        try queueSync {
            let sql = """
            SELECT DISTINCT p.id, p.display_name, p.is_name_user_edited, p.avatar_face_id,
                   p.centroid_embedding, p.centroid_schema_version, p.ai_profile_json, p.created_at, p.updated_at,
                   ma.best_quality_score
            FROM media_appearances ma
            JOIN persons p ON p.id = ma.person_id
            WHERE ma.media_item_id = ?
              AND EXISTS (
                SELECT 1 FROM face_records fr
                WHERE fr.person_id = p.id
                  AND fr.media_item_id = ma.media_item_id
                  AND fr.portrait_square_path != ''
                  AND (
                    fr.confirmation_status = 'confirmed'
                    OR (? = 1 AND fr.confirmation_status = 'proposed')
                  )
              )
            ORDER BY ma.best_quality_score DESC;
            """
            return try queryMany(sql, bindings: [.text(mediaItemID), .int(includeProposed ? 1 : 0)]) { statement in
                try Self.decodePerson(statement)
            }
        }
    }

    func fetchBestTimestamp(personID: UUID, mediaItemID: String) throws -> TimeInterval? {
        try queueSync {
            let sql = """
            SELECT timestamp FROM face_records
            WHERE person_id = ? AND media_item_id = ?
            ORDER BY quality_score DESC LIMIT 1;
            """
            return try querySingle(
                sql,
                bindings: [.text(personID.uuidString), .text(mediaItemID)]
            ) { statement in
                sqlite3_column_double(statement, 0)
            }
        }
    }

    func deleteAllMediaAppearances() throws {
        try queueSync {
            try execute(sql: "DELETE FROM media_appearances;", bindings: [])
        }
    }

    // MARK: - Index State

    func upsertIndexState(_ state: MediaIndexState) throws {
        try queueSync {
            let sql = """
            INSERT INTO index_state (media_item_id, is_indexed, last_indexed_at, frame_count)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(media_item_id) DO UPDATE SET
                is_indexed = excluded.is_indexed,
                last_indexed_at = excluded.last_indexed_at,
                frame_count = excluded.frame_count;
            """
            try execute(
                sql: sql,
                bindings: [
                    .text(state.mediaItemID),
                    .int(state.isIndexed ? 1 : 0),
                    .dateOptional(state.lastIndexedAt),
                    .int(state.frameCount),
                ]
            )
        }
    }

    func fetchIndexState(forMediaItemID mediaItemID: String) throws -> MediaIndexState? {
        try queueSync {
            let sql = "SELECT media_item_id, is_indexed, last_indexed_at, frame_count FROM index_state WHERE media_item_id = ?;"
            return try querySingle(sql, bindings: [.text(mediaItemID)]) { statement in
                try Self.decodeIndexState(statement)
            }
        }
    }

    func fetchUnindexedMediaItemIDs(from candidates: [String]) throws -> [String] {
        try queueSync {
            guard !candidates.isEmpty else { return [] }
            let indexed = try fetchIndexedMediaItemIDs(from: candidates)
            let indexedSet = Set(indexed)
            return candidates.filter { !indexedSet.contains($0) }
        }
    }

    func countIndexedMediaItems(from candidates: [String]) throws -> Int {
        try queueSync {
            try fetchIndexedMediaItemIDs(from: candidates).count
        }
    }

    func inTransaction<T>(_ work: () throws -> T) throws -> T {
        try queueSync {
            try execute(sql: "BEGIN IMMEDIATE TRANSACTION;", bindings: [])
            do {
                let result = try work()
                try execute(sql: "COMMIT;", bindings: [])
                return result
            } catch {
                try? execute(sql: "ROLLBACK;", bindings: [])
                throw error
            }
        }
    }

    private func fetchIndexedMediaItemIDs(from candidates: [String]) throws -> [String] {
        var indexed: [String] = []
        let chunkSize = 400
        var start = candidates.startIndex
        while start < candidates.endIndex {
            let end = candidates.index(start, offsetBy: chunkSize, limitedBy: candidates.endIndex) ?? candidates.endIndex
            let chunk = Array(candidates[start..<end])
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
            let sql = """
            SELECT media_item_id FROM index_state
            WHERE is_indexed = 1 AND media_item_id IN (\(placeholders));
            """
            let bindings: [SQLBinding] = chunk.map { .text($0) }
            let chunkIndexed: [String] = try queryMany(sql, bindings: bindings) { statement in
                Self.stringColumn(statement, 0)
            }
            indexed.append(contentsOf: chunkIndexed)
            start = end
        }
        return indexed
    }

    func deleteAllIndexStates() throws {
        try queueSync {
            try execute(sql: "DELETE FROM index_state;", bindings: [])
        }
    }

    func deleteIndexState(forMediaItemID mediaItemID: String) throws {
        try queueSync {
            try execute(
                sql: "DELETE FROM index_state WHERE media_item_id = ?;",
                bindings: [.text(mediaItemID)]
            )
        }
    }

    func rewritePortraitPathPrefixes(from legacyPrefix: String, to newPrefix: String) throws {
        guard legacyPrefix != newPrefix else { return }
        try queueSync {
            let records = try fetchAllFaceRecords()
            for record in records where record.portraitSquarePath.hasPrefix(legacyPrefix) {
                let suffix = String(record.portraitSquarePath.dropFirst(legacyPrefix.count))
                let updatedPath = newPrefix + suffix
                try execute(
                    sql: "UPDATE face_records SET portrait_square_path = ? WHERE id = ?;",
                    bindings: [.text(updatedPath), .text(record.id.uuidString)]
                )
            }
        }
    }

    func wipeAllTables() throws {
        try queueSync {
            try execute(sql: "DELETE FROM media_appearances;", bindings: [])
            try execute(sql: "DELETE FROM face_records;", bindings: [])
            try execute(sql: "DELETE FROM persons;", bindings: [])
            try execute(sql: "DELETE FROM index_state;", bindings: [])
        }
    }

    // MARK: - Private

    private static let faceRecordSelectSQL = """
    SELECT id, person_id, media_item_id, timestamp, face_bounding_box,
           portrait_square_path, portrait_pixel_size, embedding, embedding_schema_version,
           quality_score, confirmation_status, is_avatar_locked, created_at
    FROM face_records
    """

    private func queueSync<T>(_ work: () throws -> T) throws -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return try work()
        }
        return try queue.sync(execute: work)
    }

    private func openDatabase() throws {
        PersonLibraryStorage.migrateLegacyStorageIfNeeded()
        let url = Self.databaseURL()
        var pointer: OpaquePointer?
        if sqlite3_open(url.path, &pointer) != SQLITE_OK {
            let message = pointer.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            if let pointer {
                sqlite3_close(pointer)
            }
            throw PersonLibraryDatabaseError.openFailed(message)
        }
        db = pointer
        sqlite3_exec(db, "PRAGMA foreign_keys = ON;", nil, nil, nil)
        sqlite3_exec(db, "PRAGMA journal_mode = WAL;", nil, nil, nil)
        sqlite3_busy_timeout(db, 5_000)
    }

    private func createTablesIfNeeded() throws {
        let statements = [
            """
            CREATE TABLE IF NOT EXISTS persons (
                id TEXT PRIMARY KEY NOT NULL,
                display_name TEXT,
                avatar_face_id TEXT,
                centroid_embedding BLOB NOT NULL DEFAULT X'',
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS face_records (
                id TEXT PRIMARY KEY NOT NULL,
                person_id TEXT,
                media_item_id TEXT NOT NULL,
                timestamp REAL NOT NULL,
                face_bounding_box BLOB NOT NULL,
                portrait_square_path TEXT NOT NULL DEFAULT '',
                portrait_pixel_size INTEGER NOT NULL DEFAULT 0,
                embedding BLOB NOT NULL,
                quality_score REAL NOT NULL,
                confirmation_status TEXT NOT NULL,
                is_avatar_locked INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL,
                FOREIGN KEY(person_id) REFERENCES persons(id) ON DELETE SET NULL
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS media_appearances (
                person_id TEXT NOT NULL,
                media_item_id TEXT NOT NULL,
                appearance_count INTEGER NOT NULL DEFAULT 1,
                best_quality_score REAL NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL,
                PRIMARY KEY(person_id, media_item_id)
            );
            """,
            """
            CREATE TABLE IF NOT EXISTS index_state (
                media_item_id TEXT PRIMARY KEY NOT NULL,
                is_indexed INTEGER NOT NULL DEFAULT 0,
                last_indexed_at REAL,
                frame_count INTEGER NOT NULL DEFAULT 0
            );
            """,
            "CREATE INDEX IF NOT EXISTS idx_face_records_person ON face_records(person_id);",
            "CREATE INDEX IF NOT EXISTS idx_face_records_media ON face_records(media_item_id);",
        ]

        for sql in statements {
            try execute(sql: sql, bindings: [])
        }
        try migrateLegacyColumnsIfNeeded()
    }

    private func migrateLegacyColumnsIfNeeded() throws {
        let migrations = [
            "ALTER TABLE persons ADD COLUMN is_name_user_edited INTEGER NOT NULL DEFAULT 0;",
            "ALTER TABLE persons ADD COLUMN ai_profile_json TEXT;",
            "ALTER TABLE persons ADD COLUMN centroid_schema_version INTEGER NOT NULL DEFAULT 0;",
            "ALTER TABLE face_records ADD COLUMN embedding_schema_version INTEGER NOT NULL DEFAULT 0;",
        ]
        for sql in migrations {
            do {
                try execute(sql: sql, bindings: [])
            } catch {
                // Column likely already exists.
            }
        }

        let indexes = [
            "CREATE INDEX IF NOT EXISTS idx_face_records_status ON face_records(confirmation_status);",
            "CREATE INDEX IF NOT EXISTS idx_face_records_media_person ON face_records(media_item_id, person_id);",
            "CREATE INDEX IF NOT EXISTS idx_face_records_schema ON face_records(embedding_schema_version);",
            "CREATE INDEX IF NOT EXISTS idx_media_appearances_media ON media_appearances(media_item_id);",
        ]
        for sql in indexes {
            try? execute(sql: sql, bindings: [])
        }
    }

    private func migrateIfNeeded() throws {
        guard let db else { throw PersonLibraryDatabaseError.openFailed("database not open") }

        var version = try readUserVersion()
        if version == 0 {
            // 旧库已有表但 user_version 未设置：补齐列后视为 v2。
            try migrateLegacyColumnsIfNeeded()
            version = Int32(PersonLibraryDatabaseSchema.currentUserVersion)
            guard sqlite3_exec(
                db,
                "PRAGMA user_version = \(PersonLibraryDatabaseSchema.currentUserVersion);",
                nil,
                nil,
                nil
            ) == SQLITE_OK else {
                throw PersonLibraryDatabaseError.migrationFailed(String(cString: sqlite3_errmsg(db)))
            }
            return
        }

        while version < PersonLibraryDatabaseSchema.currentUserVersion {
            switch version {
            case 1:
                try migrateLegacyColumnsIfNeeded()
            case 2:
                try rewritePortraitPathPrefixes(
                    from: PersonLibraryStorage.legacyPortraitRootURL.path,
                    to: PersonLibraryStorage.portraitRootURL.path
                )
            default:
                break
            }
            version += 1
            guard sqlite3_exec(db, "PRAGMA user_version = \(version);", nil, nil, nil) == SQLITE_OK else {
                throw PersonLibraryDatabaseError.migrationFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    private func readUserVersion() throws -> Int32 {
        guard let db else { throw PersonLibraryDatabaseError.openFailed("database not open") }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &statement, nil) == SQLITE_OK else {
            throw PersonLibraryDatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return sqlite3_column_int(statement, 0)
    }

    private static func encodeAIProfile(_ profile: PersonAIProfile?) throws -> String? {
        guard let profile else { return nil }
        let data = try JSONEncoder().encode(profile)
        return String(data: data, encoding: .utf8)
    }

    private static func decodeAIProfile(_ json: String?) -> PersonAIProfile? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PersonAIProfile.self, from: data)
    }

    private enum SQLBinding {
        case text(String)
        case textOptional(String?)
        case int(Int)
        case double(Double)
        case float(Float)
        case blob(Data)
        case date(Date)
        case dateOptional(Date?)
    }

    private func execute(sql: String, bindings: [SQLBinding]) throws {
        guard let db else { throw PersonLibraryDatabaseError.openFailed("database not open") }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw PersonLibraryDatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        try bind(bindings, to: statement, db: db)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw PersonLibraryDatabaseError.executionFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func executeWithChangeCount(sql: String, bindings: [SQLBinding]) throws -> Int {
        try execute(sql: sql, bindings: bindings)
        guard let db else { return 0 }
        return Int(sqlite3_changes(db))
    }

    private func querySingle<T>(
        _ sql: String,
        bindings: [SQLBinding],
        map: (OpaquePointer) throws -> T
    ) throws -> T? {
        guard let db else { throw PersonLibraryDatabaseError.openFailed("database not open") }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw PersonLibraryDatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        try bind(bindings, to: statement, db: db)

        let step = sqlite3_step(statement)
        if step == SQLITE_ROW {
            return try map(statement!)
        }
        if step == SQLITE_DONE {
            return nil
        }
        throw PersonLibraryDatabaseError.executionFailed(String(cString: sqlite3_errmsg(db)))
    }

    private func queryMany<T>(
        _ sql: String,
        bindings: [SQLBinding],
        map: (OpaquePointer) throws -> T
    ) throws -> [T] {
        guard let db else { throw PersonLibraryDatabaseError.openFailed("database not open") }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw PersonLibraryDatabaseError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        try bind(bindings, to: statement, db: db)

        var results: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            results.append(try map(statement!))
        }
        return results
    }

    private func bind(_ bindings: [SQLBinding], to statement: OpaquePointer?, db: OpaquePointer?) throws {
        for (index, binding) in bindings.enumerated() {
            let position = Int32(index + 1)
            let result: Int32
            switch binding {
            case .text(let value):
                result = sqlite3_bind_text(statement, position, value, -1, Self.sqliteTransient)
            case .textOptional(let value):
                if let value {
                    result = sqlite3_bind_text(statement, position, value, -1, Self.sqliteTransient)
                } else {
                    result = sqlite3_bind_null(statement, position)
                }
            case .int(let value):
                result = sqlite3_bind_int(statement, position, Int32(value))
            case .double(let value):
                result = sqlite3_bind_double(statement, position, value)
            case .float(let value):
                result = sqlite3_bind_double(statement, position, Double(value))
            case .blob(let value):
                result = value.withUnsafeBytes { buffer in
                    sqlite3_bind_blob(statement, position, buffer.baseAddress, Int32(buffer.count), Self.sqliteTransient)
                }
            case .date(let value):
                result = sqlite3_bind_double(statement, position, value.timeIntervalSince1970)
            case .dateOptional(let value):
                if let value {
                    result = sqlite3_bind_double(statement, position, value.timeIntervalSince1970)
                } else {
                    result = sqlite3_bind_null(statement, position)
                }
            }
            guard result == SQLITE_OK else {
                let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "bind failed"
                throw PersonLibraryDatabaseError.executionFailed(message)
            }
        }
    }

    private static func decodePerson(_ statement: OpaquePointer) throws -> Person {
        let idString = stringColumn(statement, 0)
        guard let id = UUID(uuidString: idString) else { throw PersonLibraryDatabaseError.executionFailed("invalid person id") }

        let displayName = optionalStringColumn(statement, 1)
        let isNameUserEdited = sqlite3_column_int(statement, 2) != 0
        let avatarFaceID = optionalStringColumn(statement, 3).flatMap(UUID.init(uuidString:))
        let centroid = blobColumn(statement, 4)
        let centroidSchemaVersion = Int(sqlite3_column_int(statement, 5))
        let aiProfile = decodeAIProfile(optionalStringColumn(statement, 6))
        let createdAt = dateColumn(statement, 7)
        let updatedAt = dateColumn(statement, 8)

        return Person(
            id: id,
            displayName: displayName,
            isNameUserEdited: isNameUserEdited,
            avatarFaceID: avatarFaceID,
            centroidEmbedding: centroid,
            centroidSchemaVersion: centroidSchemaVersion,
            aiProfile: aiProfile,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    private static func decodeFaceRecord(_ statement: OpaquePointer) throws -> FaceRecord {
        let id = UUID(uuidString: stringColumn(statement, 0))!
        let personID = optionalStringColumn(statement, 1).flatMap(UUID.init(uuidString:))
        let mediaItemID = stringColumn(statement, 2)
        let timestamp = sqlite3_column_double(statement, 3)
        let boxData = blobColumn(statement, 4)
        let boundingBox = try JSONDecoder().decode(NormalizedRect.self, from: boxData)
        let portraitPath = stringColumn(statement, 5)
        let portraitSize = Int(sqlite3_column_int(statement, 6))
        let embedding = blobColumn(statement, 7)
        let embeddingSchemaVersion = Int(sqlite3_column_int(statement, 8))
        let quality = Float(sqlite3_column_double(statement, 9))
        let statusRaw = stringColumn(statement, 10)
        let status = FaceConfirmationStatus(rawValue: statusRaw) ?? .proposed
        let locked = sqlite3_column_int(statement, 11) != 0
        let createdAt = dateColumn(statement, 12)

        return FaceRecord(
            id: id,
            mediaItemID: mediaItemID,
            timestamp: timestamp,
            faceBoundingBox: boundingBox,
            portraitSquarePath: portraitPath,
            portraitPixelSize: portraitSize,
            embedding: embedding,
            embeddingSchemaVersion: embeddingSchemaVersion,
            qualityScore: quality,
            personID: personID,
            confirmationStatus: status,
            isAvatarLocked: locked,
            createdAt: createdAt
        )
    }

    private static func decodeMediaAppearance(_ statement: OpaquePointer) throws -> PersonMediaAppearance {
        let personID = UUID(uuidString: stringColumn(statement, 0))!
        let mediaItemID = stringColumn(statement, 1)
        let count = Int(sqlite3_column_int(statement, 2))
        let bestQuality = Float(sqlite3_column_double(statement, 3))
        let updatedAt = dateColumn(statement, 4)
        return PersonMediaAppearance(
            personID: personID,
            mediaItemID: mediaItemID,
            appearanceCount: count,
            bestQualityScore: bestQuality,
            updatedAt: updatedAt
        )
    }

    private static func decodeIndexState(_ statement: OpaquePointer) throws -> MediaIndexState {
        let mediaItemID = stringColumn(statement, 0)
        let indexed = sqlite3_column_int(statement, 1) != 0
        let lastIndexed = optionalDateColumn(statement, 2)
        let frameCount = Int(sqlite3_column_int(statement, 3))
        return MediaIndexState(
            mediaItemID: mediaItemID,
            isIndexed: indexed,
            lastIndexedAt: lastIndexed,
            frameCount: frameCount
        )
    }

    private static func stringColumn(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let cString = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: cString)
    }

    private static func optionalStringColumn(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let cString = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: cString)
    }

    private static func blobColumn(_ statement: OpaquePointer, _ index: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(statement, index) else { return Data() }
        let count = Int(sqlite3_column_bytes(statement, index))
        return Data(bytes: bytes, count: count)
    }

    private static func dateColumn(_ statement: OpaquePointer, _ index: Int32) -> Date {
        Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
    }

    private static func optionalDateColumn(_ statement: OpaquePointer, _ index: Int32) -> Date? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL else { return nil }
        return dateColumn(statement, index)
    }

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    static func databaseURL() -> URL {
        PersonLibraryStorage.databaseURL
    }
}
