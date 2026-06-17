import Foundation

/// 全局 embedding ANN 索引：小库 bruteForce，大库 hnswlib。
final class PersonEmbeddingIndex {
    static let shared = PersonEmbeddingIndex()

    enum EntryKind: String, Sendable {
        case centroid
        case prototype
    }

    struct Entry: Sendable {
        let internalID: Int
        let personID: UUID
        let faceRecordID: UUID?
        let kind: EntryKind
        let embedding: Data
    }

    private let queue = DispatchQueue(label: "com.qitengfei.LocalDouyin.person-embedding-index", qos: .userInitiated)
    private var entries: [Entry] = []
    private var hnswBridge: PersonHNSWIndexBridge?
    private var schemaVersion: Int = 0

    private init() {}

    var vectorCount: Int {
        queue.sync { entries.count }
    }

    func rebuild(from database: PersonLibraryDatabase, schemaVersion: Int) {
        let rebuilt = Self.buildEntries(from: database, schemaVersion: schemaVersion)
        queue.sync {
            entries = rebuilt
            self.schemaVersion = schemaVersion
            rebuildHNSWIfNeededLocked()
            try? persistManifestLocked(database: database, schemaVersion: schemaVersion)
        }
    }

    func invalidate() {
        queue.sync {
            entries = []
            hnswBridge = nil
            schemaVersion = 0
        }
    }

    func rankedCandidates(embedding normalized: Data, quality: Float) -> [PersonIdentityCandidate] {
        queue.sync {
            rankedCandidatesLocked(embedding: normalized, quality: quality)
        }
    }

    // MARK: - Private

    private static func buildEntries(
        from database: PersonLibraryDatabase,
        schemaVersion: Int
    ) -> [Entry] {
        let persons = (try? database.fetchAllPersons()) ?? []
        let activePersons = persons.filter {
            $0.centroidSchemaVersion == schemaVersion && !$0.centroidEmbedding.isEmpty
        }

        var rebuilt: [Entry] = []
        var nextID = 0

        for person in activePersons {
            rebuilt.append(
                Entry(
                    internalID: nextID,
                    personID: person.id,
                    faceRecordID: nil,
                    kind: .centroid,
                    embedding: PersonCentroidService.normalizeEmbedding(person.centroidEmbedding)
                )
            )
            nextID += 1

            let prototypes = ((try? database.fetchFaceRecords(forPersonID: person.id)) ?? [])
                .filter {
                    !$0.embedding.isEmpty
                        && !$0.portraitSquarePath.isEmpty
                        && $0.embeddingSchemaVersion == schemaVersion
                }
                .sorted { $0.qualityScore > $1.qualityScore }
                .prefix(PersonLibraryPreferences.matchPrototypeLimit)

            for record in prototypes {
                rebuilt.append(
                    Entry(
                        internalID: nextID,
                        personID: person.id,
                        faceRecordID: record.id,
                        kind: .prototype,
                        embedding: PersonCentroidService.normalizeEmbedding(record.embedding)
                    )
                )
                nextID += 1
            }
        }

        return rebuilt
    }

    private func rankedCandidatesLocked(embedding normalized: Data, quality: Float) -> [PersonIdentityCandidate] {
        guard !entries.isEmpty else { return [] }

        let topK = max(PersonIdentityPolicy.searchTopK, Int(sqrt(Double(entries.count))) + 1)
        let candidateInternalIDs: [Int]
        if entries.count <= PersonIdentityPolicy.bruteForceThreshold || hnswBridge == nil {
            candidateInternalIDs = bruteForceTopKLocked(query: normalized, k: topK)
        } else {
            candidateInternalIDs = hnswTopKLocked(query: normalized, k: topK)
        }

        var bestByPerson: [UUID: PersonIdentityCandidate] = [:]
        let lambda = PersonIdentityPolicy.rerankQualityLambda

        for internalID in candidateInternalIDs {
            guard let entry = entries.first(where: { $0.internalID == internalID }) else { continue }
            let distance = PersonMergeService.cosineDistance(normalized, entry.embedding)
            let effective = distance - lambda * quality
            let candidate = PersonIdentityCandidate(
                personID: entry.personID,
                effectiveDistance: effective,
                exactDistance: distance
            )
            if let existing = bestByPerson[entry.personID] {
                if candidate.effectiveDistance < existing.effectiveDistance {
                    bestByPerson[entry.personID] = candidate
                }
            } else {
                bestByPerson[entry.personID] = candidate
            }
        }

        return bestByPerson.values
            .sorted { $0.effectiveDistance < $1.effectiveDistance }
            .prefix(PersonIdentityPolicy.searchTopK)
            .map { $0 }
    }

    private func bruteForceTopKLocked(query: Data, k: Int) -> [Int] {
        entries
            .map { ($0.internalID, PersonMergeService.cosineDistance(query, $0.embedding)) }
            .sorted { $0.1 < $1.1 }
            .prefix(k)
            .map(\.0)
    }

    private func hnswTopKLocked(query: Data, k: Int) -> [Int] {
        guard let bridge = hnswBridge else {
            return bruteForceTopKLocked(query: query, k: k)
        }
        let floats = query.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard !floats.isEmpty else { return [] }
        return floats.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return [] }
            return bridge.search(base, k: k).map(\.intValue)
        }
    }

    private func rebuildHNSWIfNeededLocked() {
        hnswBridge = nil
        guard entries.count > PersonIdentityPolicy.bruteForceThreshold else { return }

        let dimension = FaceEmbeddingSchema.embeddingDimension
        let maxElements = max(entries.count + 64, 512)
        let bridge: PersonHNSWIndexBridge
        do {
            bridge = try PersonHNSWIndexBridge(
                dimension: dimension,
                maxElements: maxElements,
                m: PersonIdentityPolicy.hnswM,
                efConstruction: PersonIdentityPolicy.hnswEfConstruction,
                efSearch: PersonIdentityPolicy.hnswEfSearch
            )
        } catch {
            return
        }

        for entry in entries {
            let floats = entry.embedding.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            do {
                try floats.withUnsafeBufferPointer { buffer in
                    guard let base = buffer.baseAddress else { throw PersonLibraryStoreError.databaseUnavailable }
                    try bridge.addVector(base, internalID: entry.internalID)
                }
            } catch {
                return
            }
        }
        hnswBridge = bridge

        let indexURL = PersonLibraryStorage.embeddingIndexURL
        try? FileManager.default.createDirectory(
            at: indexURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        _ = try? bridge.save(toPath: indexURL.path)
    }

    private func persistManifestLocked(database: PersonLibraryDatabase, schemaVersion: Int) throws {
        try database.replaceEmbeddingIndexManifest(
            entries.map {
                PersonEmbeddingIndexManifestRow(
                    internalID: $0.internalID,
                    personID: $0.personID,
                    faceRecordID: $0.faceRecordID,
                    entryKind: $0.kind.rawValue,
                    schemaVersion: schemaVersion
                )
            },
            schemaVersion: schemaVersion,
            vectorCount: entries.count
        )
    }
}

enum PersonIdentityPolicy {
    static var matchThresholdHigh: Float { PersonLibraryPreferences.matchThresholdHigh }
    static var matchThresholdLow: Float { PersonLibraryPreferences.matchThresholdLow }
    static var ambiguousMatchMargin: Float { PersonLibraryPreferences.ambiguousMatchMargin }
    static var rerankQualityLambda: Float { PersonLibraryPreferences.rerankQualityLambda }
    static var searchTopK: Int { PersonLibraryPreferences.searchTopK }
    static var bruteForceThreshold: Int { PersonLibraryPreferences.bruteForceThreshold }
    static var hnswM: Int { PersonLibraryPreferences.hnswM }
    static var hnswEfConstruction: Int { PersonLibraryPreferences.hnswEfConstruction }
    static var hnswEfSearch: Int { PersonLibraryPreferences.hnswEfSearch }
}

struct PersonEmbeddingIndexManifestRow: Sendable {
    let internalID: Int
    let personID: UUID
    let faceRecordID: UUID?
    let entryKind: String
    let schemaVersion: Int
}
