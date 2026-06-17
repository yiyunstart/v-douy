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
    private var pendingEmbeddingIndexRebuild = false

    var storeDidChange: AnyPublisher<Void, Never> {
        changePublisher.publisher
    }

    init(database: PersonLibraryDatabase = PersonLibraryDatabase()) {
        self.database = database
        ingestQueue.setSpecific(key: ingestQueueKey, value: 1)
        portraitCache.countLimit = 128
        ensurePortraitRootExists()
        performIngestSync {
            rebuildEmbeddingIndexLocked()
        }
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
        let ingestResult: IngestResult = try runStoreTransaction {
            let schema = input.embeddingSchemaVersion
            let resolvedAssignment: (personID: UUID, isNew: Bool, status: FaceConfirmationStatus)

            if let assignToPersonID {
                guard try database.fetchPerson(id: assignToPersonID) != nil else {
                    throw PersonLibraryStoreError.personNotFound
                }
                resolvedAssignment = (assignToPersonID, false, .confirmed)
            } else {
                let (persons, prototypes) = try matchingContextLocked(schemaVersion: schema)
                let decision = PersonIdentityResolver.resolve(
                    embedding: input.embedding,
                    quality: input.qualityScore,
                    persons: persons,
                    prototypesByPersonID: prototypes
                )
                switch decision {
                case .createNew:
                    let normalized = PersonCentroidService.normalizeEmbedding(input.embedding)
                    let newPerson = Person(
                        centroidEmbedding: normalized,
                        centroidSchemaVersion: schema
                    )
                    try database.insertPerson(newPerson)
                    createdPersonID = newPerson.id
                    resolvedAssignment = (newPerson.id, true, .confirmed)
                case .assignExisting(let personID, _):
                    guard try database.fetchPerson(id: personID) != nil else {
                        throw PersonLibraryStoreError.personNotFound
                    }
                    resolvedAssignment = (personID, false, .confirmed)
                }
            }

            let resolvedPersonID = resolvedAssignment.personID
            let isNewPerson = resolvedAssignment.isNew
            let status = resolvedAssignment.status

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

    /// v2：单视频 track 代表脸入库（质量门控 + 对齐 + 二段阈值）。
    @discardableResult
    func ingestTrackRepresentative(_ representative: VideoTrackRepresentative) throws -> UUID {
        try performIngestSync {
            try ingestTrackRepresentativeLocked(representative)
        }
    }

    private func ingestTrackRepresentativeLocked(_ representative: VideoTrackRepresentative) throws -> UUID {
        try ensureReadyForIngestLocked()

        var createdPersonID: UUID?
        let personID: UUID = try runStoreTransaction {
            let obs = representative.bestObservation
            let schema = FaceEmbeddingService.currentSchemaVersion
            let (persons, prototypes) = try matchingContextLocked(schemaVersion: schema)
            let decision = PersonIdentityResolver.resolve(
                embedding: obs.embedding,
                quality: obs.qualityComposite,
                persons: persons,
                prototypesByPersonID: prototypes
            )

            let resolvedPersonID: UUID
            let status: FaceConfirmationStatus
            switch decision {
            case .createNew:
                let normalized = PersonCentroidService.normalizeEmbedding(obs.embedding)
                let newPerson = Person(
                    centroidEmbedding: normalized,
                    centroidSchemaVersion: schema
                )
                try database.insertPerson(newPerson)
                resolvedPersonID = newPerson.id
                status = .confirmed
                createdPersonID = newPerson.id
            case .assignExisting(let personID, _):
                guard try database.fetchPerson(id: personID) != nil else {
                    throw PersonLibraryStoreError.personNotFound
                }
                resolvedPersonID = personID
                status = .confirmed
            }

            guard var resolvedPerson = try database.fetchPerson(id: resolvedPersonID) else {
                throw PersonLibraryStoreError.personNotFound
            }
            let existingRecords = try database.fetchFaceRecords(forPersonID: resolvedPersonID)
            let result = try ingestTrackPortraitLocked(
                representative: representative,
                resolvedPersonID: resolvedPersonID,
                existingRecords: existingRecords,
                resolvedPerson: &resolvedPerson,
                status: status
            )
            return result.personID
        }

        if let createdPersonID {
            scheduleAISuggestions(for: createdPersonID)
        }
        notifyChange(debounced: batchIngestDepth > 0)
        return personID
    }

    /// 扫帧结束后批量入库 track 代表并标记视频已索引。
    func finalizeVideoIdentity(
        for mediaItem: MediaItem,
        representatives: [VideoTrackRepresentative],
        sampledFrameCount: Int,
        path: PersonLibraryIndexingPath
    ) throws {
        try performIngestSync {
            guard !isMediaIndexed(mediaItem.id) else { return }

            var affectedPersonIDs: Set<UUID> = []
            for representative in representatives {
                let personID = try ingestTrackRepresentativeLocked(representative)
                affectedPersonIDs.insert(personID)
            }

            for personID in affectedPersonIDs {
                try recomputeCentroidLocked(personID: personID)
                try updateAvatarFaceIDFromVideoLocked(personID: personID, mediaItemID: mediaItem.id)
            }

            let state = MediaIndexState(
                mediaItemID: mediaItem.id,
                isIndexed: true,
                portraitCached: true,
                lastIndexedAt: Date(),
                frameCount: sampledFrameCount,
                personCount: representatives.count,
                indexingMode: VideoIndexingPolicy.indexingMode.rawValue,
                indexingPath: path.rawValue
            )
            try database.upsertIndexState(state)
            invalidateMatchCacheLocked()
            notifyChange(debounced: batchIngestDepth > 0)
        }
    }

    private func ingestTrackPortraitLocked(
        representative: VideoTrackRepresentative,
        resolvedPersonID: UUID,
        existingRecords: [FaceRecord],
        resolvedPerson: inout Person,
        status: FaceConfirmationStatus
    ) throws -> IngestResult {
        let obs = representative.bestObservation
        let sameVideoPortraits = existingRecords.filter {
            $0.mediaItemID == representative.mediaItemID && !$0.portraitSquarePath.isEmpty
        }

        if let currentBest = sameVideoPortraits.max(by: { $0.qualityScore < $1.qualityScore }),
           obs.qualityComposite <= currentBest.qualityScore {
            try updateMediaAppearanceLocked(
                personID: resolvedPersonID,
                mediaItemID: representative.mediaItemID,
                quality: obs.qualityComposite
            )
            resolvedPerson.updatedAt = Date()
            try database.updatePerson(resolvedPerson)
            return IngestResult(personID: resolvedPersonID, record: currentBest)
        }

        let sameVideoRecords = existingRecords.filter { $0.mediaItemID == representative.mediaItemID }
        for record in sameVideoRecords {
            if !record.portraitSquarePath.isEmpty {
                deletePortraitFile(at: record.portraitSquarePath)
            }
            if let chipPath = record.alignedChipPath, !chipPath.isEmpty {
                AlignedChipStore.delete(at: chipPath)
            }
            try database.deleteFaceRecord(id: record.id)
        }

        let recordID = UUID()
        let portraitPath = try savePortraitLocked(
            jpegData: obs.portraitJPEGData,
            personID: resolvedPersonID,
            recordID: recordID
        )
        let alignedChipPath = try AlignedChipStore.save(
            chip: obs.alignedChip,
            personID: resolvedPersonID,
            recordID: recordID
        )

        let faceRecord = FaceRecord(
            id: recordID,
            mediaItemID: representative.mediaItemID,
            timestamp: obs.timestamp,
            faceBoundingBox: obs.boundingBox,
            portraitSquarePath: portraitPath,
            portraitPixelSize: obs.portraitPixelSize,
            embedding: obs.embedding,
            embeddingSchemaVersion: FaceEmbeddingService.currentSchemaVersion,
            qualityScore: obs.qualityComposite,
            personID: resolvedPersonID,
            confirmationStatus: status,
            createdAt: Date(),
            alignedChipPath: alignedChipPath,
            poseYaw: obs.poseYaw,
            posePitch: obs.posePitch,
            blurScore: obs.blurScore,
            qualityComposite: obs.qualityComposite,
            screenTime: representative.screenTime
        )

        try database.insertFaceRecord(faceRecord)
        invalidateMatchCacheLocked()
        try updateMediaAppearanceLocked(
            personID: resolvedPersonID,
            mediaItemID: representative.mediaItemID,
            quality: obs.qualityComposite
        )
        resolvedPerson.updatedAt = Date()
        try database.updatePerson(resolvedPerson)
        return IngestResult(personID: resolvedPersonID, record: faceRecord)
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

    func deleteFace(recordID: UUID) throws {
        try performIngestSync {
            guard let record = try database.fetchFaceRecord(id: recordID) else {
                throw PersonLibraryStoreError.recordNotFound
            }

            let personID = record.personID
            if !record.portraitSquarePath.isEmpty {
                deletePortraitFile(at: record.portraitSquarePath)
            }
            if let chipPath = record.alignedChipPath, !chipPath.isEmpty {
                AlignedChipStore.delete(at: chipPath)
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

    /// 将指定脸图设为 Person 全局展示头像（锁定，优先于 quality 自动选择）。
    func setPortraitAsAvatar(recordID: UUID) throws {
        try performIngestSync {
            guard var record = try database.fetchFaceRecord(id: recordID),
                  let personID = record.personID,
                  !record.portraitSquarePath.isEmpty else {
                throw PersonLibraryStoreError.recordNotFound
            }

            let records = try database.fetchFaceRecords(forPersonID: personID)
            for var face in records {
                let locked = face.id == recordID
                guard face.isAvatarLocked != locked else { continue }
                face.isAvatarLocked = locked
                try database.updateFaceRecord(face)
            }

            guard var person = try database.fetchPerson(id: personID) else {
                throw PersonLibraryStoreError.personNotFound
            }
            person.avatarFaceID = recordID
            person.updatedAt = Date()
            try database.updatePerson(person)
            invalidatePortraitCache(for: personID)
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
            try PersonFeedbackStore.recordMerge(
                database: database,
                sourcePersonID: sourceID,
                targetPersonID: targetID
            )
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
            try PersonFeedbackStore.recordSplit(
                database: database,
                movedRecordID: recordID,
                remainingPersonID: sourcePersonID
            )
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
            for record in records {
                if let chipPath = record.alignedChipPath, !chipPath.isEmpty {
                    AlignedChipStore.delete(at: chipPath)
                }
            }

            PortraitCacheStore.deleteAll()

            if fileManager.fileExists(atPath: portraitRootURL().path) {
                try fileManager.removeItem(at: portraitRootURL())
            }
            if fileManager.fileExists(atPath: PersonLibraryStorage.alignedChipRootURL.path) {
                try fileManager.removeItem(at: PersonLibraryStorage.alignedChipRootURL)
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
            for record in records {
                if let chipPath = record.alignedChipPath, !chipPath.isEmpty {
                    AlignedChipStore.delete(at: chipPath)
                }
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
        if database.isInTransaction {
            pendingEmbeddingIndexRebuild = true
            return
        }
        rebuildEmbeddingIndexLocked()
    }

    /// 事务提交后再重建 ANN，避免 db 队列 ↔ embedding 队列互相等待。
    private func runStoreTransaction<T>(_ work: () throws -> T) throws -> T {
        let result = try database.inTransaction(work)
        flushPendingEmbeddingIndexRebuildLocked()
        return result
    }

    private func flushPendingEmbeddingIndexRebuildLocked() {
        guard pendingEmbeddingIndexRebuild else { return }
        pendingEmbeddingIndexRebuild = false
        rebuildEmbeddingIndexLocked()
    }

    private func rebuildEmbeddingIndexLocked() {
        guard database.isReady else { return }
        let schema = FaceEmbeddingService.currentSchemaVersion
        PersonEmbeddingIndex.shared.rebuild(from: database, schemaVersion: schema)
    }

    /// M4：Chinese Whispers 全库整理。
    func organizePersonGraph() throws -> Int {
        try performIngestSync {
            try ensureDatabaseReadyLocked()
            let schema = FaceEmbeddingService.currentSchemaVersion
            let applied = try PersonGraphClusteringService.runOrganize(
                store: self,
                database: database,
                schemaVersion: schema
            )
            if applied > 0 {
                notifyChange(debounced: false)
            }
            return applied
        }
    }

    /// M5：从 aligned chip 批量 re-embed，无需重扫视频。
    @discardableResult
    func reembedFromChips() throws -> Int {
        try performIngestSync {
            try ensureDatabaseReadyLocked()
            let records = try database.fetchAllFaceRecords()
            var updated = 0
            for var record in records {
                guard let chipPath = record.alignedChipPath,
                      !chipPath.isEmpty,
                      let image = UIImage(contentsOfFile: chipPath)?.cgImage else {
                    continue
                }
                let embedding = try FaceEmbeddingService.generateEmbedding(fromAligned: image)
                record = FaceRecord(
                    id: record.id,
                    mediaItemID: record.mediaItemID,
                    timestamp: record.timestamp,
                    faceBoundingBox: record.faceBoundingBox,
                    portraitSquarePath: record.portraitSquarePath,
                    portraitPixelSize: record.portraitPixelSize,
                    embedding: embedding,
                    embeddingSchemaVersion: FaceEmbeddingService.currentSchemaVersion,
                    qualityScore: record.qualityScore,
                    personID: record.personID,
                    confirmationStatus: record.confirmationStatus,
                    isAvatarLocked: record.isAvatarLocked,
                    createdAt: record.createdAt,
                    alignedChipPath: record.alignedChipPath,
                    poseYaw: record.poseYaw,
                    posePitch: record.posePitch,
                    blurScore: record.blurScore,
                    qualityComposite: record.qualityComposite,
                    screenTime: record.screenTime
                )
                try database.updateFaceRecord(record)
                updated += 1
            }

            let personIDs = Set(records.compactMap(\.personID))
            for personID in personIDs {
                try recomputeCentroidLocked(personID: personID)
            }
            rebuildEmbeddingIndexLocked()
            notifyChange(debounced: false)
            return updated
        }
    }

    func rebuildVectorIndexOnly() throws {
        try performIngestSync {
            try ensureDatabaseReadyLocked()
            rebuildEmbeddingIndexLocked()
            notifyChange(debounced: false)
        }
    }

    func embeddingIndexVectorCount() -> Int {
        PersonEmbeddingIndex.shared.vectorCount
    }

    func hardPairCount() throws -> Int {
        try database.countHardPairs()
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
        try database.fetchFeedPersons(forMediaItemID: mediaItemID)
    }

    struct FeedPersonAvatarEntry {
        let id: UUID
        let image: UIImage?
        let name: String
    }

    func feedPersonAvatarEntries(for mediaItemID: String) throws -> [FeedPersonAvatarEntry] {
        var entries = try feedEntriesFromFaceRecords(mediaItemID)

        if entries.isEmpty, PersonLibraryPreferences.portraitCachingEnabled {
            entries = try feedEntriesFromPortraitCache(mediaItemID)
        } else if !PersonLibraryPreferences.faceRecognitionEnabled,
                  PersonLibraryPreferences.portraitCachingEnabled {
            // 仅阶段一：以脸槽数量为准，每张脸一个出镜者
            let cacheEntries = try feedEntriesFromPortraitCache(mediaItemID)
            if cacheEntries.count > entries.count {
                entries = cacheEntries
            }
        }
        return entries
    }

    private func feedEntriesFromPortraitCache(_ mediaItemID: String) throws -> [FeedPersonAvatarEntry] {
        let slots = PortraitCacheStore.loadFaceSlots(for: mediaItemID)
        let sorted = slots.sorted { $0.qualityScore > $1.qualityScore }
        let faceSlots = sorted.filter(\.eligibleForRecognition)
        let displaySlots = faceSlots.isEmpty ? sorted : sorted.filter(\.eligibleForRecognition)
        var entries: [FeedPersonAvatarEntry] = []
        for (index, slot) in displaySlots.enumerated() {
            guard let image = UIImage(contentsOfFile: slot.portraitPath) else { continue }
            let label: String
            if !slot.eligibleForRecognition {
                label = "画面"
            } else {
                label = displaySlots.count > 1 ? "出镜者 \(index + 1)" : "出镜者"
            }
            entries.append(
                FeedPersonAvatarEntry(
                    id: Self.portraitCachePlaceholderPersonID(for: mediaItemID, slotID: slot.slotID),
                    image: image,
                    name: label
                )
            )
        }
        return entries
    }

    /// 仅头像缓存、尚未建 Person 时 Feed 占位 ID（按脸槽稳定）。
    static func portraitCachePlaceholderPersonID(for mediaItemID: String, slotID: UUID) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for (offset, byte) in mediaItemID.utf8.enumerated() {
            bytes[offset % 16] ^= byte
        }
        withUnsafeBytes(of: slotID.uuid) { slotBytes in
            for offset in 0..<16 {
                bytes[offset] ^= slotBytes[offset]
            }
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(
            uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3],
                bytes[4], bytes[5], bytes[6], bytes[7],
                bytes[8], bytes[9], bytes[10], bytes[11],
                bytes[12], bytes[13], bytes[14], bytes[15]
            )
        )
    }

    static func legacyPortraitSlotID(for mediaItemID: String) -> UUID {
        portraitCachePlaceholderPersonID(
            for: mediaItemID,
            slotID: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        )
    }

    /// 无脸中心帧占位槽（稳定 ID，不参与阶段二）。
    static func fallbackFrameSlotID(for mediaItemID: String) -> UUID {
        portraitCachePlaceholderPersonID(
            for: mediaItemID,
            slotID: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
        )
    }

    private func feedEntriesFromFaceRecords(_ mediaItemID: String) throws -> [FeedPersonAvatarEntry] {
        let records = try database.fetchFaceRecords(forMediaItemID: mediaItemID)
            .filter { !$0.portraitSquarePath.isEmpty && $0.personID != nil }

        var bestByPerson: [UUID: FaceRecord] = [:]
        for record in records {
            guard let personID = record.personID else { continue }
            if let existing = bestByPerson[personID] {
                if (record.screenTime ?? 0, record.qualityScore) > (existing.screenTime ?? 0, existing.qualityScore) {
                    bestByPerson[personID] = record
                }
            } else {
                bestByPerson[personID] = record
            }
        }

        var entries: [FeedPersonAvatarEntry] = []
        for personID in bestByPerson.keys {
            guard let person = try database.fetchPerson(id: personID) else { continue }
            entries.append(
                FeedPersonAvatarEntry(
                    id: person.id,
                    image: feedPortraitImage(for: person),
                    name: displayName(for: person)
                )
            )
        }

        let screenTime: (UUID) -> TimeInterval = { personID in
            bestByPerson[personID]?.screenTime ?? 0
        }
        entries.sort { screenTime($0.id) > screenTime($1.id) }
        return entries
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
                portraitCached: isPortraitCached(mediaItem.id),
                lastIndexedAt: Date(),
                frameCount: sampledFrameCount
            )
            try database.upsertIndexState(state)
            invalidateMatchCacheLocked()
            notifyChange(debounced: batchIngestDepth > 0)
        }
    }

    func mediaItemIDs(forPersonID personID: UUID) throws -> [String] {
        try database.fetchMediaAppearances(forPersonID: personID).map(\.mediaItemID)
    }

    func mediaAppearances(forPersonID personID: UUID) throws -> [PersonMediaAppearance] {
        try database.fetchMediaAppearances(forPersonID: personID)
    }

    func bestTimestamp(forPersonID personID: UUID, mediaItemID: String) throws -> TimeInterval? {
        try database.fetchBestTimestamp(personID: personID, mediaItemID: mediaItemID)
    }

    /// 清理无头像的脏数据（历史版本每次检测都会插入空记录）。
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

    func indexProgress(forCatalogItemIDs ids: [String], pendingQueueCount: Int) throws -> PersonLibraryIndexProgress {
        let indexed = try database.countIndexedMediaItems(from: ids)
        let portraitCached = ids.filter { hasPortraitCacheContent(for: $0) }.count
        return PersonLibraryIndexProgress(
            portraitCachedCount: portraitCached,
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

    /// 播放页头像：该人多张 portrait 时随机取一张；仅一张则固定显示。
    func feedPortraitImage(for person: Person) -> UIImage? {
        let records = (try? database.fetchFaceRecords(forPersonID: person.id)) ?? []
        let paths = records
            .filter {
                !$0.portraitSquarePath.isEmpty
                    && FileManager.default.fileExists(atPath: $0.portraitSquarePath)
            }
            .map(\.portraitSquarePath)

        guard let path = paths.count <= 1 ? paths.first : paths.randomElement() else {
            return portraitImage(for: person)
        }
        return UIImage(contentsOfFile: path)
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

    func isPortraitCached(_ mediaItemID: String) -> Bool {
        (try? indexState(for: mediaItemID)?.portraitCached) == true
    }

    /// 磁盘上已有可展示的头像裁切（含 draft）。
    func hasPortraitCacheContent(for mediaItemID: String) -> Bool {
        PortraitCacheStore.loadFaceSlots(for: mediaItemID).contains {
            FileManager.default.fileExists(atPath: $0.portraitPath)
        }
    }

    /// 播放/扫帧过程中即时写入 draft，Feed 可立刻显示；后续质量更高时覆盖同槽。
    func publishPortraitDraft(
        mediaItemID: String,
        slotID: UUID,
        candidate: PortraitCachingPipeline.Candidate,
        eligibleForRecognition: Bool = true
    ) {
        do {
            let updated = try PortraitCacheStore.saveOrUpgradeSlot(
                mediaItemID: mediaItemID,
                slotID: slotID,
                jpegData: candidate.portraitJPEGData,
                timestamp: candidate.timestamp,
                qualityScore: candidate.qualityComposite,
                portraitPixelSize: candidate.portraitPixelSize,
                faceBoundingBox: candidate.boundingBox,
                asDraft: true,
                eligibleForRecognition: eligibleForRecognition
            )
            if updated {
                notifyChange(debounced: false)
            }
        } catch {
            PersonLibraryLog.logger.debug(
                "Portrait draft save failed for \(mediaItemID, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    func removePortraitFallbackDraft(for mediaItemID: String) {
        if PortraitCacheStore.removeSlot(
            for: mediaItemID,
            slotID: Self.fallbackFrameSlotID(for: mediaItemID)
        ) {
            notifyChange(debounced: false)
        }
    }

    /// 当前偏好下该视频两阶段是否都已完成。
    func isMediaProcessingComplete(_ mediaItemID: String) -> Bool {
        let cacheDone = !PersonLibraryPreferences.portraitCachingEnabled || isPortraitCached(mediaItemID)
        let recognitionDone = !PersonLibraryPreferences.faceRecognitionEnabled || isMediaIndexed(mediaItemID)
        return cacheDone && recognitionDone
    }

    func unprocessedMediaItemIDs(from candidates: [String]) throws -> [String] {
        try candidates.filter { !isMediaProcessingComplete($0) }
    }

    /// 阶段一结束：写入全部脸槽并标记 portrait_cached。
    func finalizePortraitCache(
        for mediaItem: MediaItem,
        faceSlots: [(slotID: UUID, candidate: PortraitCachingPipeline.Candidate)],
        fallbackFrame: PortraitCachingPipeline.Candidate?,
        sampledFrameCount: Int,
        path: PersonLibraryIndexingPath
    ) throws {
        try performIngestSync {
            guard !isPortraitCached(mediaItem.id) else {
                try PortraitCacheStore.finalizeDrafts(for: mediaItem.id)
                return
            }

            PortraitCacheStore.removeSlot(
                for: mediaItem.id,
                slotID: Self.fallbackFrameSlotID(for: mediaItem.id)
            )

            var allSlots: [(slotID: UUID, candidate: PortraitCachingPipeline.Candidate, eligible: Bool)] = []
            for entry in faceSlots {
                allSlots.append((entry.slotID, entry.candidate, true))
            }
            if faceSlots.isEmpty, let fallbackFrame {
                allSlots.append((
                    Self.fallbackFrameSlotID(for: mediaItem.id),
                    fallbackFrame,
                    false
                ))
            }

            guard !allSlots.isEmpty else {
                try markPortraitCacheAttemptComplete(mediaItem.id, frameCount: sampledFrameCount)
                return
            }

            for entry in allSlots {
                try PortraitCacheStore.saveOrUpgradeSlot(
                    mediaItemID: mediaItem.id,
                    slotID: entry.slotID,
                    jpegData: entry.candidate.portraitJPEGData,
                    timestamp: entry.candidate.timestamp,
                    qualityScore: entry.candidate.qualityComposite,
                    portraitPixelSize: entry.candidate.portraitPixelSize,
                    faceBoundingBox: entry.candidate.boundingBox,
                    asDraft: false,
                    eligibleForRecognition: entry.eligible
                )
            }
            try PortraitCacheStore.finalizeDrafts(for: mediaItem.id)

            if !PersonLibraryPreferences.faceRecognitionEnabled {
                try materializePortraitOnlyPersonsLocked(
                    for: mediaItem,
                    slots: allSlots.map { ($0.slotID, $0.candidate, $0.eligible) }
                )
            }

            var state = try database.fetchIndexState(forMediaItemID: mediaItem.id)
                ?? MediaIndexState(mediaItemID: mediaItem.id)
            state.portraitCached = true
            state.lastIndexedAt = Date()
            state.frameCount = max(state.frameCount, sampledFrameCount)
            state.personCount = max(state.personCount, allSlots.count)
            state.indexingPath = path.rawValue
            try database.upsertIndexState(state)
            notifyChange(debounced: batchIngestDepth > 0)
        }
    }

    /// 未开阶段二时：每张脸槽对应一个独立 Person（不做跨脸归并）。
    private func materializePortraitOnlyPersonsLocked(
        for mediaItem: MediaItem,
        slots: [(slotID: UUID, candidate: PortraitCachingPipeline.Candidate, eligibleForRecognition: Bool)]
    ) throws {
        try ensureDatabaseReadyLocked()
        let sorted = slots.sorted { $0.candidate.qualityComposite > $1.candidate.qualityComposite }
        let faceSlots = sorted.filter(\.eligibleForRecognition)

        for (index, entry) in sorted.enumerated() {
            let personID = Self.portraitCachePlaceholderPersonID(
                for: mediaItem.id,
                slotID: entry.slotID
            )
            let displayName: String
            if !entry.eligibleForRecognition {
                displayName = "画面"
            } else {
                let faceIndex = faceSlots.firstIndex(where: { $0.slotID == entry.slotID }) ?? index
                displayName = faceSlots.count > 1 ? "出镜者 \(faceIndex + 1)" : "出镜者"
            }

            var person = try database.fetchPerson(id: personID)
            if person == nil {
                person = Person(id: personID, displayName: displayName)
                try database.insertPerson(person!)
            } else if person?.displayName?.isEmpty != false, person?.isNameUserEdited != true {
                person?.displayName = displayName
            }

            guard var resolvedPerson = person else { continue }

            let existingForSlot = try database.fetchFaceRecords(forMediaItemID: mediaItem.id)
                .filter { $0.personID == personID && !$0.portraitSquarePath.isEmpty }

            if let currentBest = existingForSlot.max(by: { $0.qualityScore < $1.qualityScore }),
               entry.candidate.qualityComposite <= currentBest.qualityScore {
                try updateMediaAppearanceLocked(
                    personID: personID,
                    mediaItemID: mediaItem.id,
                    quality: entry.candidate.qualityComposite
                )
                continue
            }

            for record in existingForSlot {
                if !record.portraitSquarePath.isEmpty {
                    deletePortraitFile(at: record.portraitSquarePath)
                }
                try database.deleteFaceRecord(id: record.id)
            }

            let recordID = UUID()
            let portraitPath = try savePortraitLocked(
                jpegData: entry.candidate.portraitJPEGData,
                personID: personID,
                recordID: recordID
            )

            let faceRecord = FaceRecord(
                id: recordID,
                mediaItemID: mediaItem.id,
                timestamp: entry.candidate.timestamp,
                faceBoundingBox: entry.candidate.boundingBox,
                portraitSquarePath: portraitPath,
                portraitPixelSize: entry.candidate.portraitPixelSize,
                embedding: Data(),
                embeddingSchemaVersion: 0,
                qualityScore: entry.candidate.qualityComposite,
                personID: personID,
                confirmationStatus: .proposed,
                createdAt: Date(),
                qualityComposite: entry.candidate.qualityComposite,
                screenTime: 0
            )
            try database.insertFaceRecord(faceRecord)
            try updateMediaAppearanceLocked(
                personID: personID,
                mediaItemID: mediaItem.id,
                quality: entry.candidate.qualityComposite
            )

            resolvedPerson.avatarFaceID = recordID
            resolvedPerson.updatedAt = Date()
            if resolvedPerson.displayName?.isEmpty != false, !resolvedPerson.isNameUserEdited {
                resolvedPerson.displayName = displayName
            }
            try database.updatePerson(resolvedPerson)
            invalidatePortraitCache(for: personID)
        }
        invalidateMatchCacheLocked()
    }

    func markPortraitCacheAttemptComplete(_ mediaItemID: String, frameCount: Int) throws {
        try performIngestSync {
            guard !isPortraitCached(mediaItemID) else { return }
            var state = try database.fetchIndexState(forMediaItemID: mediaItemID)
                ?? MediaIndexState(mediaItemID: mediaItemID)
            state.portraitCached = true
            state.lastIndexedAt = Date()
            state.frameCount = frameCount
            try database.upsertIndexState(state)
            notifyChange(debounced: batchIngestDepth > 0)
        }
    }

    /// 阶段二：从已缓存头像裁切做人脸识别（无需重扫视频）。
    func recognizeFromPortraitCache(for mediaItem: MediaItem) throws {
        guard PersonLibraryPreferences.faceRecognitionEnabled else { return }
        guard !isMediaIndexed(mediaItem.id) else { return }

        let slots = PortraitCacheStore.recognitionEligibleFaceSlots(for: mediaItem.id)
        guard !slots.isEmpty else { return }

        var representatives: [VideoTrackRepresentative] = []
        for slot in slots {
            guard let crop = UIImage(contentsOfFile: slot.portraitPath)?.cgImage else { continue }
            let metrics = FaceQualityGate.Metrics(
                blurScore: 0.5,
                poseYaw: 0,
                posePitch: 0,
                widthFractionOfShortEdge: 0.5,
                faceScore: slot.qualityScore,
                qualityComposite: slot.qualityScore,
                missingLandmarkCount: 0
            )
            let observation = try FaceEmbeddingPipeline.processPortraitCrop(
                portraitCGImage: crop,
                originalBoundingBox: slot.faceBoundingBox,
                timestamp: slot.timestamp,
                qualityMetrics: metrics,
                bucketIndex: 0
            )
            representatives.append(
                VideoTrackRepresentative(
                    trackID: slot.slotID,
                    mediaItemID: mediaItem.id,
                    bestObservation: observation,
                    hitCount: 1,
                    screenTime: 0,
                    firstTimestamp: slot.timestamp,
                    lastTimestamp: slot.timestamp
                )
            )
        }
        guard !representatives.isEmpty else { return }

        try finalizeVideoIdentity(
            for: mediaItem,
            representatives: representatives,
            sampledFrameCount: 0,
            path: .background
        )
    }

    /// Feed 能否展示至少一个可读头像（含 draft 裁切图）。
    func hasDisplayableAvatar(for mediaItemID: String) -> Bool {
        if hasPortraitCacheContent(for: mediaItemID) { return true }
        guard let entries = try? feedPersonAvatarEntries(for: mediaItemID) else { return false }
        return entries.contains { $0.image != nil }
    }

    /// DB 标记已缓存但 portrait-cache 文件缺失（例如无脸仍被 mark complete）。
    func hasMissingPortraitCacheFiles(for mediaItemID: String) -> Bool {
        guard (try? indexState(for: mediaItemID)?.portraitCached) == true else { return false }
        return PortraitCacheStore.loadManifest(for: mediaItemID) == nil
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
            for record in records {
                if let chipPath = record.alignedChipPath, !chipPath.isEmpty {
                    AlignedChipStore.delete(at: chipPath)
                }
            }
            try database.deleteMediaAppearances(forMediaItemID: mediaItemID)
            PortraitCacheStore.delete(for: mediaItemID)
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
            portraitCached: isPortraitCached(mediaItemID),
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
                portraitCached: isPortraitCached(mediaItemID),
                lastIndexedAt: Date(),
                frameCount: frameCount
            )
            try database.upsertIndexState(state)
            invalidateMatchCacheLocked()
            notifyChange(debounced: batchIngestDepth > 0)
        }
    }

    func unindexedMediaItemIDs(from candidates: [String]) throws -> [String] {
        try unprocessedMediaItemIDs(from: candidates)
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
        let chipRoot = PersonLibraryStorage.alignedChipRootURL
        if !fileManager.fileExists(atPath: chipRoot.path) {
            try? fileManager.createDirectory(at: chipRoot, withIntermediateDirectories: true)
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
