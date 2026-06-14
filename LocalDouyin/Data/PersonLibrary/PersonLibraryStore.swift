import Combine
import Foundation
import UIKit

enum PersonLibraryStoreError: LocalizedError, Equatable {
    case portraitSaveFailed
    case recordNotFound
    case personNotFound
    case invalidMerge
    case databaseUnavailable
    case embeddingRebuildRequired

    var errorDescription: String? {
        switch self {
        case .portraitSaveFailed: return "保存人物头像失败。"
        case .recordNotFound: return "找不到人脸记录。"
        case .personNotFound: return "找不到人员。"
        case .invalidMerge: return "无法合并同一人员。"
        case .databaseUnavailable: return "人员库数据库不可用，请重启应用。"
        case .embeddingRebuildRequired: return "特征后端已变更，请先在设置中重建人脸索引。"
        }
    }
}

/// 人员库门面：SQLite + Application Support/PersonLibrary/ 文件存储。
final class PersonLibraryStore {
    static let shared = PersonLibraryStore()

    private let database: PersonLibraryDatabase
    private let changePublisher = ChangePublisher()
    private let fileManager = FileManager.default
    private let ingestQueue = DispatchQueue(label: "com.qitengfei.LocalDouyin.person-library.ingest", qos: .utility)
    private let ingestQueueKey = DispatchSpecificKey<UInt8>()
    private let portraitCache = NSCache<NSString, UIImage>()
    private var batchIngestDepth = 0
    private var debounceWorkItem: DispatchWorkItem?
    private var aiSuggestionTasks: [UUID: Task<Void, Never>] = [:]
    private var matchCache: (schemaVersion: Int, persons: [Person], prototypes: [UUID: [Data]])?

    var storeDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    init(database: PersonLibraryDatabase = PersonLibraryDatabase()) {
        self.database = database
        ingestQueue.setSpecific(key: ingestQueueKey, value: 1)
        portraitCache.countLimit = 128
        ensurePortraitRootExists()
    }

    /// 串行 ingest 队列；已在队列上时直接执行，避免嵌套 `sync` 自死锁。
    private func performIngestSync<T>(_ work: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: ingestQueueKey) != nil {
            return try work()
        }
        return try ingestQueue.sync(execute: work)
    }

    // MARK: - Batch / Notify

    func beginBatchIngest() {
        performIngestSync { batchIngestDepth += 1 }
    }

    func endBatchIngest() {
        performIngestSync {
            batchIngestDepth = max(0, batchIngestDepth - 1)
            if batchIngestDepth == 0 {
                flushPendingChangeNotification()
            }
        }
    }

    func flushPendingChangeNotification() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        changePublisher.send()
    }

    // MARK: - Ingest

    struct IngestInput {
        let mediaItemID: String
        let timestamp: TimeInterval
        let boundingBox: NormalizedRect
        let embedding: Data
        let embeddingSchemaVersion: Int
        let qualityScore: Float
        let portraitJPEGData: Data?
        let portraitPixelSize: Int
    }

    @discardableResult
    func ingestDetectedFace(_ input: IngestInput, assignToPersonID: UUID? = nil) throws -> UUID {
        try performIngestSync {
            try ingestDetectedFaceLocked(input, assignToPersonID: assignToPersonID).personID
        }
    }

    private struct IngestResult {
        let personID: UUID
        let record: FaceRecord?
    }

    private func ingestDetectedFaceLocked(
        _ input: IngestInput,
        assignToPersonID: UUID? = nil
    ) throws -> IngestResult {
        try ensureReadyForIngestLocked()

        var createdPersonID: UUID?
        let ingestResult: IngestResult = try database.inTransaction {
            let schema = input.embeddingSchemaVersion
            let match: PersonMergeService.MatchResult?
            if assignToPersonID == nil {
                let (persons, prototypes) = try matchingContextLocked(schemaVersion: schema)
                match = PersonMergeService.findBestPersonMatch(
                    embedding: input.embedding,
                    persons: persons,
                    prototypesByPersonID: prototypes
                )
            } else {
                match = nil
            }

            let resolvedPersonID: UUID
            var isNewPerson = false

            if let assignToPersonID {
                guard try database.fetchPerson(id: assignToPersonID) != nil else {
                    throw PersonLibraryStoreError.personNotFound
                }
                resolvedPersonID = assignToPersonID
            } else if let match {
                resolvedPersonID = match.person.id
            } else {
                let normalized = PersonCentroidService.normalizeEmbedding(input.embedding)
                let newPerson = Person(
                    centroidEmbedding: normalized,
                    centroidSchemaVersion: schema
                )
                try database.insertPerson(newPerson)
                resolvedPersonID = newPerson.id
                isNewPerson = true
                createdPersonID = newPerson.id
            }

            let status = try confirmationStatusForIngestLocked(
                personID: resolvedPersonID,
                mediaItemID: input.mediaItemID,
                isNewPerson: isNewPerson
            )

            guard var resolvedPerson = try database.fetchPerson(id: resolvedPersonID) else {
                throw PersonLibraryStoreError.personNotFound
            }

            let existingRecords = try database.fetchFaceRecords(forPersonID: resolvedPersonID)

            return try ingestSingleBestPortraitForVideoLocked(
                input: input,
                resolvedPersonID: resolvedPersonID,
                existingRecords: existingRecords,
                resolvedPerson: &resolvedPerson,
                status: status
            )
        }

        if let createdPersonID {
            scheduleAISuggestions(for: createdPersonID)
        }

        notifyChange(debounced: batchIngestDepth > 0)
        return ingestResult
    }

    /// 每个视频只保留 1 张最清晰脸图；采样过程中更清晰的会替换并删除旧的。
    private func ingestSingleBestPortraitForVideoLocked(
        input: IngestInput,
        resolvedPersonID: UUID,
        existingRecords: [FaceRecord],
        resolvedPerson: inout Person,
        status: FaceConfirmationStatus
    ) throws -> IngestResult {
        let sameVideoPortraits = existingRecords.filter {
            $0.mediaItemID == input.mediaItemID && !$0.portraitSquarePath.isEmpty
        }
        let sameVideoRecords = existingRecords.filter { $0.mediaItemID == input.mediaItemID }

        guard let jpegData = input.portraitJPEGData, !jpegData.isEmpty else {
            try updateMediaAppearanceLocked(
                personID: resolvedPersonID,
                mediaItemID: input.mediaItemID,
                quality: input.qualityScore
            )
            resolvedPerson.updatedAt = Date()
            try database.updatePerson(resolvedPerson)
            return IngestResult(personID: resolvedPersonID, record: nil)
        }

        if let currentBest = sameVideoPortraits.max(by: { $0.qualityScore < $1.qualityScore }),
           input.qualityScore <= currentBest.qualityScore {
            try updateMediaAppearanceLocked(
                personID: resolvedPersonID,
                mediaItemID: input.mediaItemID,
                quality: input.qualityScore
            )
            resolvedPerson.updatedAt = Date()
            try database.updatePerson(resolvedPerson)
            return IngestResult(personID: resolvedPersonID, record: currentBest)
        }

        for record in sameVideoRecords {
            if !record.portraitSquarePath.isEmpty {
                deletePortraitFile(at: record.portraitSquarePath)
            }
            try database.deleteFaceRecord(id: record.id)
        }

        let recordID = UUID()
        let portraitPath = try savePortraitLocked(
            jpegData: jpegData,
            personID: resolvedPersonID,
            recordID: recordID
        )

        let faceRecord = FaceRecord(
            id: recordID,
            mediaItemID: input.mediaItemID,
            timestamp: input.timestamp,
            faceBoundingBox: input.boundingBox,
            portraitSquarePath: portraitPath,
            portraitPixelSize: input.portraitPixelSize,
            embedding: input.embedding,
            embeddingSchemaVersion: input.embeddingSchemaVersion,
            qualityScore: input.qualityScore,
            personID: resolvedPersonID,
            confirmationStatus: status,
            createdAt: Date()
        )

        try database.insertFaceRecord(faceRecord)
        invalidateMatchCacheLocked()
        try updateMediaAppearanceLocked(
            personID: resolvedPersonID,
            mediaItemID: input.mediaItemID,
            quality: input.qualityScore
        )
        resolvedPerson.updatedAt = Date()
        try database.updatePerson(resolvedPerson)
        return IngestResult(personID: resolvedPersonID, record: faceRecord)
    }

    // MARK: - Mutations

    func confirmFace(recordID: UUID) throws {
        try performIngestSync {
            guard var record = try database.fetchFaceRecord(id: recordID) else {
                throw PersonLibraryStoreError.recordNotFound
            }
            record.confirmationStatus = .confirmed
            try database.updateFaceRecord(record)

            if let personID = record.personID {
                try recomputeCentroidLocked(personID: personID)
                try updateAvatarFaceIDLocked(personID: personID)
                invalidatePortraitCache(for: personID)
            }
            notifyChange(debounced: false)
        }
    }

    func deleteFace(recordID: UUID) throws {
        try performIngestSync {
            guard let record = try database.fetchFaceRecord(id: recordID) else {
                throw PersonLibraryStoreError.recordNotFound
            }

            let personID = record.personID
            if !record.portraitSquarePath.isEmpty {
                deletePortraitFile(at: record.portraitSquarePath)
            }
            try database.deleteFaceRecord(id: recordID)

            if let personID {
                let remaining = try database.fetchFaceRecords(forPersonID: personID)
                if remaining.isEmpty {
                    cancelAISuggestion(for: personID)
                    try database.deletePerson(id: personID)
                    invalidatePortraitCache(for: personID)
                } else {
                    try recomputeCentroidLocked(personID: personID)
                    try updateAvatarFaceIDLocked(personID: personID)
                    invalidatePortraitCache(for: personID)
                }
            }
            notifyChange(debounced: false)
        }
    }

    func updatePersonName(personID: UUID, name: String) throws {
        try performIngestSync {
            guard var person = try database.fetchPerson(id: personID) else {
                throw PersonLibraryStoreError.personNotFound
            }
            person.displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            person.isNameUserEdited = true
            person.updatedAt = Date()
            try database.updatePerson(person)
            cancelAISuggestion(for: personID)
            notifyChange(debounced: false)
        }
    }

    func mergePersons(sourceID: UUID, into targetID: UUID) throws {
        try performIngestSync {
            guard sourceID != targetID else { throw PersonLibraryStoreError.invalidMerge }
            guard try database.fetchPerson(id: sourceID) != nil,
                  try database.fetchPerson(id: targetID) != nil else {
                throw PersonLibraryStoreError.personNotFound
            }

            let sourceRecords = try database.fetchFaceRecords(forPersonID: sourceID)
            try database.reassignFaceRecords(from: sourceID, to: targetID)
            for record in sourceRecords where !record.portraitSquarePath.isEmpty {
                try migratePortraitFile(record: record, toPersonID: targetID)
            }

            cancelAISuggestion(for: sourceID)
            try database.deleteMediaAppearances(forPersonID: sourceID)
            try database.deletePerson(id: sourceID)
            try removePortraitDirectoryIfEmpty(personID: sourceID)

            try rebuildMediaAppearancesLocked(for: targetID)
            try recomputeCentroidLocked(personID: targetID)
            try updateAvatarFaceIDLocked(personID: targetID)
            invalidatePortraitCache(for: sourceID)
            invalidatePortraitCache(for: targetID)
            notifyChange(debounced: false)
        }
    }

    func splitFaceToNewPerson(recordID: UUID) throws -> UUID {
        try performIngestSync {
            guard var record = try database.fetchFaceRecord(id: recordID),
                  let sourcePersonID = record.personID else {
                throw PersonLibraryStoreError.recordNotFound
            }

            let normalized = PersonCentroidService.normalizeEmbedding(record.embedding)
            let newPerson = Person(
                centroidEmbedding: normalized,
                centroidSchemaVersion: record.embeddingSchemaVersion
            )
            try database.insertPerson(newPerson)

            record.personID = newPerson.id
            try database.updateFaceRecord(record)
            if !record.portraitSquarePath.isEmpty {
                try migratePortraitFile(record: record, toPersonID: newPerson.id)
            }

            try rebuildMediaAppearancesLocked(for: sourcePersonID)
            try rebuildMediaAppearancesLocked(for: newPerson.id)
            try recomputeCentroidLocked(personID: sourcePersonID)
            try recomputeCentroidLocked(personID: newPerson.id)
            try updateAvatarFaceIDLocked(personID: sourcePersonID)
            try updateAvatarFaceIDLocked(personID: newPerson.id)
            scheduleAISuggestions(for: newPerson.id)
            invalidatePortraitCache(for: sourcePersonID)
            invalidatePortraitCache(for: newPerson.id)
            notifyChange(debounced: false)
            return newPerson.id
        }
    }

    func deleteAllData() throws {
        try performIngestSync {
            aiSuggestionTasks.values.forEach { $0.cancel() }
            aiSuggestionTasks.removeAll()
            portraitCache.removeAllObjects()

            let records = try database.fetchAllFaceRecords()
            for record in records where !record.portraitSquarePath.isEmpty {
                deletePortraitFile(at: record.portraitSquarePath)
            }

            if fileManager.fileExists(atPath: portraitRootURL().path) {
                try fileManager.removeItem(at: portraitRootURL())
            }
            ensurePortraitRootExists()

            try database.wipeAllTables()
            invalidateMatchCacheLocked()
            notifyChange(debounced: false)
        }
    }

    func clearIndexStatesOnly() throws {
        try performIngestSync {
            try ensureDatabaseReadyLocked()
            try database.deleteAllIndexStates()
            notifyChange(debounced: false)
        }
    }

    /// 保留人员名称，清除脸图样本、质心、出现记录与索引状态，供 embedding 后端切换后重扫。
    func rebuildFaceEmbeddingIndex() throws {
        try performIngestSync {
            try ensureDatabaseReadyLocked()

            let records = try database.fetchAllFaceRecords()
            for record in records where !record.portraitSquarePath.isEmpty {
                deletePortraitFile(at: record.portraitSquarePath)
            }

            try database.deleteAllFaceRecords()
            try database.deleteAllMediaAppearances()
            try database.deleteAllIndexStates()
            try database.resetAllPersonCentroids()

            portraitCache.removeAllObjects()
            invalidateMatchCacheLocked()
            notifyChange(debounced: false)
        }
    }

    // MARK: - Centroid & Avatar

    func recomputeCentroid(personID: UUID) throws {
        try performIngestSync {
            try recomputeCentroidLocked(personID: personID)
        }
    }

    private func recomputeCentroidLocked(personID: UUID) throws {
        guard var person = try database.fetchPerson(id: personID) else {
            throw PersonLibraryStoreError.personNotFound
        }

        let faces = try database.fetchFaceRecords(forPersonID: personID)
        let activeSchema = faces.map(\.embeddingSchemaVersion).filter { $0 > 0 }.max()
            ?? FaceEmbeddingService.currentSchemaVersion

        let schemaFaces = faces.filter {
            $0.embeddingSchemaVersion == activeSchema || $0.embeddingSchemaVersion == 0
        }

        if let centroid = PersonCentroidService.recompute(personID: personID, faces: schemaFaces) {
            person.centroidEmbedding = centroid
            person.centroidSchemaVersion = activeSchema
        } else {
            person.centroidEmbedding = Data()
            person.centroidSchemaVersion = 0
        }
        person.updatedAt = Date()
        try database.updatePerson(person)
        invalidateMatchCacheLocked()
    }

    private func matchingContextLocked(schemaVersion: Int) throws -> ([Person], [UUID: [Data]]) {
        if let cache = matchCache, cache.schemaVersion == schemaVersion {
            return (cache.persons, cache.prototypes)
        }

        let persons = try database.fetchAllPersons().filter {
            $0.centroidSchemaVersion == schemaVersion || $0.centroidEmbedding.isEmpty
        }
        let prototypes = try matchPrototypesLocked(for: persons, schemaVersion: schemaVersion)
        matchCache = (schemaVersion, persons, prototypes)
        return (persons, prototypes)
    }

    private func matchPrototypesLocked(
        for persons: [Person],
        schemaVersion: Int
    ) throws -> [UUID: [Data]] {
        var prototypes: [UUID: [Data]] = [:]
        for person in persons {
            let embeddings = try database.fetchFaceRecords(forPersonID: person.id)
                .filter {
                    !$0.embedding.isEmpty
                        && !$0.portraitSquarePath.isEmpty
                        && ($0.embeddingSchemaVersion == schemaVersion || $0.embeddingSchemaVersion == 0)
                }
                .sorted { $0.qualityScore > $1.qualityScore }
                .prefix(PersonLibraryConstants.matchPrototypeLimit)
                .map(\.embedding)
            if !embeddings.isEmpty {
                prototypes[person.id] = embeddings
            }
        }
        return prototypes
    }

    private func ensureDatabaseReadyLocked() throws {
        guard database.isReady else {
            throw PersonLibraryStoreError.databaseUnavailable
        }
    }

    private func ensureReadyForIngestLocked() throws {
        try ensureDatabaseReadyLocked()
        if PersonLibraryPreferences.needsEmbeddingRebuild(
            resolvedBackend: FaceEmbeddingService.resolvedBackend()
        ) {
            throw PersonLibraryStoreError.embeddingRebuildRequired
        }
    }

    private func invalidateMatchCacheLocked() {
        matchCache = nil
    }

    private func invalidateMatchCache() {
        performIngestSync { invalidateMatchCacheLocked() }
    }

    @discardableResult
    private func updateAvatarFaceIDLocked(personID: UUID) throws -> UUID? {
        guard var person = try database.fetchPerson(id: personID) else {
            throw PersonLibraryStoreError.personNotFound
        }

        let portraits = try database.fetchFaceRecords(forPersonID: personID)
            .filter { !$0.portraitSquarePath.isEmpty }

        let lockedBest = portraits
            .filter(\.isAvatarLocked)
            .max(by: { $0.qualityScore < $1.qualityScore })
        let unlockedBest = portraits
            .filter { !$0.isAvatarLocked }
            .max(by: { $0.qualityScore < $1.qualityScore })

        let bestID = lockedBest?.id ?? unlockedBest?.id ?? portraits.max(by: { $0.qualityScore < $1.qualityScore })?.id
        person.avatarFaceID = bestID
        person.updatedAt = Date()
        try database.updatePerson(person)
        invalidatePortraitCache(for: personID)
        return bestID
    }

    private func updateAvatarFaceIDFromVideoLocked(personID: UUID, mediaItemID: String) throws {
        guard var person = try database.fetchPerson(id: personID) else {
            throw PersonLibraryStoreError.personNotFound
        }

        let portraits = try database.fetchFaceRecords(forPersonID: personID)
            .filter { $0.mediaItemID == mediaItemID && !$0.portraitSquarePath.isEmpty }

        guard let best = portraits.max(by: { $0.qualityScore < $1.qualityScore }) else {
            _ = try updateAvatarFaceIDLocked(personID: personID)
            return
        }

        person.avatarFaceID = best.id
        person.updatedAt = Date()
        try database.updatePerson(person)
        invalidatePortraitCache(for: personID)
    }

    // MARK: - Queries

    func allPersons() throws -> [Person] {
        try database.fetchAllPersons()
    }

    func faceRecords(forPersonID personID: UUID) throws -> [FaceRecord] {
        try database.fetchFaceRecords(forPersonID: personID)
    }

    func personsForMediaItem(_ mediaItemID: String) throws -> [Person] {
        try database.fetchFeedPersons(
            forMediaItemID: mediaItemID,
            includeProposed: PersonLibraryPreferences.showProposedInFeed
        )
    }

    struct FeedPersonAvatarEntry {
        let id: UUID
        let image: UIImage?
        let name: String
    }

    struct FeedPersonAvatarGroups {
        let proposed: [FeedPersonAvatarEntry]
        let confirmed: [FeedPersonAvatarEntry]
    }

    func feedPersonAvatarGroups(for mediaItemID: String) throws -> FeedPersonAvatarGroups {
        let persons = try personsForMediaItem(mediaItemID)
        let proposed: [FeedPersonAvatarEntry] = []
        var confirmed: [FeedPersonAvatarEntry] = []

        for person in persons {
            let entry = FeedPersonAvatarEntry(
                id: person.id,
                image: portraitImage(for: person, mediaItemID: mediaItemID),
                name: displayName(for: person)
            )
            confirmed.append(entry)
        }

        return FeedPersonAvatarGroups(proposed: proposed, confirmed: confirmed)
    }

    private func confirmationStatusForIngestLocked(
        personID: UUID,
        mediaItemID: String,
        isNewPerson: Bool
    ) throws -> FaceConfirmationStatus {
        _ = personID
        _ = mediaItemID
        _ = isNewPerson
        return .confirmed
    }

    func videoIndexingMode(forPersonID personID: UUID, mediaItemID: String) throws -> VideoPersonIndexingMode {
        let records = try database.fetchFaceRecords(forPersonID: personID)
        let appearsInOtherVideo = records.contains {
            $0.mediaItemID != mediaItemID && !$0.portraitSquarePath.isEmpty
        }
        return appearsInOtherVideo ? .crossVideoLink : .establishGallery
    }

    /// 扫帧/播放采样结束后：用本视频保留的最清晰脸图（或无脸时的最清晰帧）完成索引。
    func finalizeVideoIfReady(for mediaItem: MediaItem, sampledFrameCount: Int = 0) throws {
        try performIngestSync {
            guard !isMediaIndexed(mediaItem.id) else { return }
            guard let personID = try primaryPersonID(forMediaItemID: mediaItem.id) else { return }
            guard try portraitCount(forPersonID: personID, mediaItemID: mediaItem.id) >= 1 else {
                return
            }
            try recomputeCentroidLocked(personID: personID)
            try updateAvatarFaceIDFromVideoLocked(personID: personID, mediaItemID: mediaItem.id)
            let state = MediaIndexState(
                mediaItemID: mediaItem.id,
                isIndexed: true,
                lastIndexedAt: Date(),
                frameCount: sampledFrameCount
            )
            try database.upsertIndexState(state)
            invalidateMatchCacheLocked()
            notifyChange(debounced: batchIngestDepth > 0)
        }
    }

    private func isPersonConfirmedInVideo(personID: UUID, mediaItemID: String) -> Bool {
        let records = (try? database.fetchFaceRecords(forPersonID: personID)) ?? []
        return records.contains {
            $0.mediaItemID == mediaItemID
                && !$0.portraitSquarePath.isEmpty
                && $0.confirmationStatus == .confirmed
        }
    }

    func mediaItemIDs(forPersonID personID: UUID) throws -> [String] {
        try database.fetchMediaAppearances(forPersonID: personID).map(\.mediaItemID)
    }

    func bestTimestamp(forPersonID personID: UUID, mediaItemID: String) throws -> TimeInterval? {
        try database.fetchBestTimestamp(personID: personID, mediaItemID: mediaItemID)
    }

    func personIDsWithPendingConfirmation() throws -> [UUID] {
        try database.fetchPersonIDsWithProposedFaces()
    }

    /// 清理无头像的 proposed 脏数据（历史版本每次检测都会插入空记录）。
    @discardableResult
    func pruneEmptyProposedFaceRecords() throws -> Int {
        try performIngestSync {
            let removed = try database.deleteEmptyPortraitProposedFaceRecords()
            if removed > 0 {
                notifyChange(debounced: false)
            }
            return removed
        }
    }

    func proposedPortraitCount(for personID: UUID) throws -> Int {
        try database.countProposedPortraitFaceRecords(forPersonID: personID)
    }

    func confirmAllProposedFaces(for personID: UUID) throws {
        try performIngestSync {
            let proposed = try database.fetchFaceRecords(forPersonID: personID)
                .filter { $0.confirmationStatus == .proposed && !$0.portraitSquarePath.isEmpty }
            for record in proposed {
                var copy = record
                copy.confirmationStatus = .confirmed
                try database.updateFaceRecord(copy)
            }
            try recomputeCentroidLocked(personID: personID)
            try updateAvatarFaceIDLocked(personID: personID)
            invalidatePortraitCache(for: personID)
            notifyChange(debounced: false)
        }
    }

    func indexProgress(forCatalogItemIDs ids: [String], pendingQueueCount: Int) throws -> PersonLibraryIndexProgress {
        let indexed = try database.countIndexedMediaItems(from: ids)
        return PersonLibraryIndexProgress(
            indexedCount: indexed,
            totalCount: ids.count,
            pendingQueueCount: pendingQueueCount
        )
    }

    func showsAIBadge(for person: Person) -> Bool {
        guard !person.isNameUserEdited else { return false }
        if person.aiProfile?.suggestedName?.isEmpty == false { return true }
        return person.displayName?.isEmpty ?? true
    }

    func bio(for person: Person) -> String? {
        if person.isNameUserEdited { return nil }
        return person.aiProfile?.suggestedBio
    }

    func portraitImage(for person: Person, mediaItemID: String? = nil) -> UIImage? {
        let cacheKey: NSString
        if let mediaItemID {
            cacheKey = "\(person.id.uuidString)-\(mediaItemID)" as NSString
        } else {
            cacheKey = person.id.uuidString as NSString
        }
        if let cached = portraitCache.object(forKey: cacheKey) {
            return cached
        }

        let image: UIImage?
        if let mediaItemID {
            let records = (try? database.fetchFaceRecords(forPersonID: person.id)) ?? []
            let path = records
                .filter { $0.mediaItemID == mediaItemID && !$0.portraitSquarePath.isEmpty }
                .max(by: { $0.qualityScore < $1.qualityScore })?
                .portraitSquarePath
            image = path.flatMap { UIImage(contentsOfFile: $0) } ?? portraitImage(for: person)
        } else if let avatarID = person.avatarFaceID,
                  let record = try? database.fetchFaceRecord(id: avatarID),
                  !record.portraitSquarePath.isEmpty {
            image = UIImage(contentsOfFile: record.portraitSquarePath)
        } else {
            let records = (try? database.fetchFaceRecords(forPersonID: person.id)) ?? []
            let path = records
                .filter { !$0.portraitSquarePath.isEmpty }
                .max(by: { $0.qualityScore < $1.qualityScore })?
                .portraitSquarePath
            image = path.flatMap { UIImage(contentsOfFile: $0) }
        }

        if let image {
            portraitCache.setObject(image, forKey: cacheKey)
        }
        return image
    }

    func person(id: UUID) -> Person? {
        try? database.fetchPerson(id: id)
    }

    func displayName(for person: Person) -> String {
        if person.isNameUserEdited, let name = person.displayName, !name.isEmpty {
            return name
        }
        if let suggested = person.aiProfile?.suggestedName, !suggested.isEmpty {
            return suggested
        }
        if let name = person.displayName, !name.isEmpty {
            return name
        }
        return PlaceholderNameGenerator.name(for: person.id)
    }

    func indexState(for mediaItemID: String) throws -> MediaIndexState? {
        try database.fetchIndexState(forMediaItemID: mediaItemID)
    }

    func isMediaIndexed(_ mediaItemID: String) -> Bool {
        (try? indexState(for: mediaItemID)?.isIndexed) == true
    }

    /// Feed 能否展示至少一个可读头像。
    func hasDisplayableAvatar(for mediaItemID: String) -> Bool {
        guard let groups = try? feedPersonAvatarGroups(for: mediaItemID) else { return false }
        return groups.confirmed.contains { $0.image != nil }
            || groups.proposed.contains { $0.image != nil }
    }

    /// 库里有头像路径但磁盘文件已丢失（例如旧 Caches 被系统清理）。
    func hasMissingPortraitFiles(for mediaItemID: String) -> Bool {
        guard let records = try? database.fetchFaceRecords(forMediaItemID: mediaItemID) else {
            return false
        }
        return records.contains {
            !$0.portraitSquarePath.isEmpty && !fileManager.fileExists(atPath: $0.portraitSquarePath)
        }
    }

    /// 清除单条视频的索引与脸图，供播放页触发重建。
    func resetMediaItemForReindexing(_ mediaItemID: String) throws {
        try performIngestSync {
            try ensureDatabaseReadyLocked()

            let records = try database.deleteFaceRecords(forMediaItemID: mediaItemID)
            for record in records where !record.portraitSquarePath.isEmpty {
                deletePortraitFile(at: record.portraitSquarePath)
            }
            try database.deleteMediaAppearances(forMediaItemID: mediaItemID)
            try database.deleteIndexState(forMediaItemID: mediaItemID)

            let affectedPersonIDs = Set(records.compactMap(\.personID))
            for personID in affectedPersonIDs {
                let remaining = try database.fetchFaceRecords(forPersonID: personID)
                if remaining.isEmpty {
                    cancelAISuggestion(for: personID)
                    try database.deletePerson(id: personID)
                    invalidatePortraitCache(for: personID)
                } else {
                    try recomputeCentroidLocked(personID: personID)
                    try updateAvatarFaceIDLocked(personID: personID)
                    invalidatePortraitCache(for: personID)
                }
            }

            portraitCache.removeAllObjects()
            invalidateMatchCacheLocked()
            notifyChange(debounced: false)
        }
    }

    func primaryPersonID(forMediaItemID mediaItemID: String) throws -> UUID? {
        let records = try database.fetchFaceRecords(forMediaItemID: mediaItemID)
        return records.compactMap(\.personID).first
    }

    func personIDs(forMediaItemID mediaItemID: String) throws -> [UUID] {
        let records = try database.fetchFaceRecords(forMediaItemID: mediaItemID)
        return Array(Set(records.compactMap(\.personID)))
    }

    func fetchPerson(id: UUID) throws -> Person? {
        try database.fetchPerson(id: id)
    }

    func appearanceCount(personID: UUID, mediaItemID: String) throws -> Int {
        try database.fetchMediaAppearance(personID: personID, mediaItemID: mediaItemID)?.appearanceCount ?? 0
    }

    func applyGeneratedAIProfile(_ profile: PersonAIProfile, personID: UUID) throws {
        try performIngestSync {
            guard var person = try database.fetchPerson(id: personID),
                  !person.isNameUserEdited else { return }
            person.aiProfile = profile
            person.updatedAt = Date()
            try database.updatePerson(person)
            notifyChange(debounced: false)
        }
    }

    func portraitCount(forPersonID personID: UUID, mediaItemID: String) throws -> Int {
        try database.fetchFaceRecords(forPersonID: personID)
            .filter { $0.mediaItemID == mediaItemID && !$0.portraitSquarePath.isEmpty }
            .count
    }

    /// 无脸视频：写入中心帧头像并建档，不参与 embedding 匹配。
    func ingestFallbackFramePortrait(
        mediaItemID: String,
        timestamp: TimeInterval,
        jpegData: Data,
        pixelSize: Int,
        qualityScore: Float,
        boundingBox: NormalizedRect
    ) throws -> UUID {
        try performIngestSync {
            try ensureDatabaseReadyLocked()

            let existing = try database.fetchFaceRecords(forMediaItemID: mediaItemID)
            if existing.contains(where: { !$0.portraitSquarePath.isEmpty }) {
                if let personID = existing.compactMap(\.personID).first {
                    return personID
                }
            }

            let newPerson = Person(
                centroidEmbedding: Data(),
                centroidSchemaVersion: FaceEmbeddingService.currentSchemaVersion
            )
            try database.insertPerson(newPerson)

            let recordID = UUID()
            let portraitPath = try savePortraitLocked(
                jpegData: jpegData,
                personID: newPerson.id,
                recordID: recordID
            )

            let faceRecord = FaceRecord(
                id: recordID,
                mediaItemID: mediaItemID,
                timestamp: timestamp,
                faceBoundingBox: boundingBox,
                portraitSquarePath: portraitPath,
                portraitPixelSize: pixelSize,
                embedding: Data(),
                embeddingSchemaVersion: FaceEmbeddingService.currentSchemaVersion,
                qualityScore: qualityScore,
                personID: newPerson.id,
                confirmationStatus: .confirmed,
                createdAt: Date()
            )

            try database.insertFaceRecord(faceRecord)
            invalidateMatchCacheLocked()
            try updateMediaAppearanceLocked(
                personID: newPerson.id,
                mediaItemID: mediaItemID,
                quality: qualityScore
            )

            var person = newPerson
            person.avatarFaceID = recordID
            person.updatedAt = Date()
            try database.updatePerson(person)

            notifyChange(debounced: batchIngestDepth > 0)
            return newPerson.id
        }
    }

    func markMediaIndexed(_ mediaItemID: String, frameCount: Int) throws {
        let state = MediaIndexState(
            mediaItemID: mediaItemID,
            isIndexed: true,
            lastIndexedAt: Date(),
            frameCount: frameCount
        )
        try database.upsertIndexState(state)
    }

    /// 一次索引尝试结束（含失败、无脸）：标记已处理以免队列反复重试；若已有脸图则顺带完成质心与头像。
    func markMediaIndexingAttemptComplete(_ mediaItemID: String, frameCount: Int) throws {
        try performIngestSync {
            guard !isMediaIndexed(mediaItemID) else { return }
            if let personID = try primaryPersonID(forMediaItemID: mediaItemID),
               try portraitCount(forPersonID: personID, mediaItemID: mediaItemID) >= 1 {
                try recomputeCentroidLocked(personID: personID)
                try updateAvatarFaceIDFromVideoLocked(personID: personID, mediaItemID: mediaItemID)
            }
            let state = MediaIndexState(
                mediaItemID: mediaItemID,
                isIndexed: true,
                lastIndexedAt: Date(),
                frameCount: frameCount
            )
            try database.upsertIndexState(state)
            invalidateMatchCacheLocked()
            notifyChange(debounced: batchIngestDepth > 0)
        }
    }

    func unindexedMediaItemIDs(from candidates: [String]) throws -> [String] {
        try database.fetchUnindexedMediaItemIDs(from: candidates)
    }

    // MARK: - Private

    private func notifyChange(debounced: Bool) {
        if debounced {
            scheduleDebouncedChangeNotification()
        } else {
            flushPendingChangeNotification()
        }
    }

    private func scheduleDebouncedChangeNotification() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.changePublisher.send()
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func rebuildMediaAppearancesLocked(for personID: UUID) throws {
        try database.deleteMediaAppearances(forPersonID: personID)
        let faces = try database.fetchFaceRecords(forPersonID: personID)
        var statsByMedia: [String: (count: Int, bestQuality: Float)] = [:]

        for face in faces {
            var stats = statsByMedia[face.mediaItemID] ?? (0, 0)
            stats.count += 1
            stats.bestQuality = max(stats.bestQuality, face.qualityScore)
            statsByMedia[face.mediaItemID] = stats
        }

        for (mediaItemID, stats) in statsByMedia {
            let appearance = PersonMediaAppearance(
                personID: personID,
                mediaItemID: mediaItemID,
                appearanceCount: stats.count,
                bestQualityScore: stats.bestQuality,
                updatedAt: Date()
            )
            try database.upsertMediaAppearance(appearance)
        }
    }

    private func updateMediaAppearanceLocked(personID: UUID, mediaItemID: String, quality: Float) throws {
        let existing = try database.fetchMediaAppearance(personID: personID, mediaItemID: mediaItemID)
        let appearance = PersonMediaAppearance(
            personID: personID,
            mediaItemID: mediaItemID,
            appearanceCount: (existing?.appearanceCount ?? 0) + 1,
            bestQualityScore: max(existing?.bestQualityScore ?? 0, quality),
            updatedAt: Date()
        )
        try database.upsertMediaAppearance(appearance)
    }

    private func scheduleAISuggestions(for personID: UUID) {
        cancelAISuggestion(for: personID)
        aiSuggestionTasks[personID] = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.ingestQueue.async { self.aiSuggestionTasks[personID] = nil } }

            do {
                guard !Task.isCancelled else { return }
                let appearances = try self.database.fetchMediaAppearances(forPersonID: personID)
                let records = try self.database.fetchFaceRecords(forPersonID: personID)
                let portraitData = records
                    .filter { !$0.portraitSquarePath.isEmpty }
                    .max(by: { $0.qualityScore < $1.qualityScore })
                    .flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0.portraitSquarePath)) }

                let context = PersonAISuggestionContext(
                    videoCount: appearances.count,
                    appearanceCount: appearances.reduce(0) { $0 + $1.appearanceCount },
                    portraitJPEGData: portraitData
                )
                let profile = await PersonAISuggestionService.generateSuggestions(
                    for: personID,
                    context: context
                )

                try self.performIngestSync {
                    guard !Task.isCancelled else { return }
                    guard var person = try self.database.fetchPerson(id: personID),
                          !person.isNameUserEdited else { return }
                    person.aiProfile = profile
                    person.updatedAt = Date()
                    try self.database.updatePerson(person)
                    self.notifyChange(debounced: false)
                }
            } catch {
                PersonLibraryLog.logger.error("AI suggestion failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func cancelAISuggestion(for personID: UUID) {
        aiSuggestionTasks[personID]?.cancel()
        aiSuggestionTasks[personID] = nil
    }

    private func invalidatePortraitCache(for personID: UUID?) {
        guard let personID else { return }
        portraitCache.removeObject(forKey: personID.uuidString as NSString)
    }

    private func migratePortraitFile(record: FaceRecord, toPersonID: UUID) throws {
        guard !record.portraitSquarePath.isEmpty else { return }
        let sourceURL = URL(fileURLWithPath: record.portraitSquarePath)
        guard fileManager.fileExists(atPath: sourceURL.path) else { return }

        let targetDirectory = portraitRootURL().appendingPathComponent(toPersonID.uuidString, isDirectory: true)
        if !fileManager.fileExists(atPath: targetDirectory.path) {
            try fileManager.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        }

        let targetURL = targetDirectory.appendingPathComponent("\(record.id.uuidString).jpg")
        if sourceURL.path != targetURL.path {
            if fileManager.fileExists(atPath: targetURL.path) {
                try fileManager.removeItem(at: targetURL)
            }
            try fileManager.moveItem(at: sourceURL, to: targetURL)
            var updated = record
            updated = FaceRecord(
                id: record.id,
                mediaItemID: record.mediaItemID,
                timestamp: record.timestamp,
                faceBoundingBox: record.faceBoundingBox,
                portraitSquarePath: targetURL.path,
                portraitPixelSize: record.portraitPixelSize,
                embedding: record.embedding,
                embeddingSchemaVersion: record.embeddingSchemaVersion,
                qualityScore: record.qualityScore,
                personID: toPersonID,
                confirmationStatus: record.confirmationStatus,
                isAvatarLocked: record.isAvatarLocked,
                createdAt: record.createdAt
            )
            try database.updateFaceRecord(updated)
        }
    }

    private func removePortraitDirectoryIfEmpty(personID: UUID) {
        let directory = portraitRootURL().appendingPathComponent(personID.uuidString, isDirectory: true)
        guard fileManager.fileExists(atPath: directory.path),
              (try? fileManager.contentsOfDirectory(atPath: directory.path))?.isEmpty == true else {
            return
        }
        try? fileManager.removeItem(at: directory)
    }

    private func portraitRootURL() -> URL {
        PersonLibraryStorage.portraitRootURL
    }

    private func ensurePortraitRootExists() {
        let root = portraitRootURL()
        if !fileManager.fileExists(atPath: root.path) {
            try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        }
    }

    private func savePortraitLocked(jpegData: Data, personID: UUID, recordID: UUID) throws -> String {
        let directory = portraitRootURL().appendingPathComponent(personID.uuidString, isDirectory: true)
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let fileURL = directory.appendingPathComponent("\(recordID.uuidString).jpg")
        do {
            try jpegData.write(to: fileURL, options: .atomic)
            return fileURL.path
        } catch {
            throw PersonLibraryStoreError.portraitSaveFailed
        }
    }

    private func deletePortraitFile(at path: String) {
        guard !path.isEmpty else { return }
        try? fileManager.removeItem(atPath: path)
    }
}
