import Foundation

struct PersonMergeSuggestion: Sendable, Identifiable {
    let id = UUID()
    let sourcePersonIDs: [UUID]
    let targetPersonID: UUID
    let confidence: Float
    let autoApply: Bool
}

struct PersonSplitSuggestion: Sendable, Identifiable {
    let id = UUID()
    let personID: UUID
    let faceRecordGroups: [[UUID]]
    let confidence: Float
}

/// M4：全库图聚类整理（Chinese Whispers + kNN 图）。
enum PersonGraphClusteringService {
    static let neighborCount = 16

    static func suggestMerges(database: PersonLibraryDatabase, schemaVersion: Int) throws -> [PersonMergeSuggestion] {
        let nodes = try prototypeNodes(database: database, schemaVersion: schemaVersion)
        guard nodes.count >= 2 else { return [] }

        let edges = buildKNNEdges(nodes: nodes, k: neighborCount)
        let labels = ChineseWhispers.cluster(nodeCount: nodes.count, edges: edges)

        var groups: [Int: [PrototypeNode]] = [:]
        for (index, node) in nodes.enumerated() {
            groups[labels[index], default: []].append(node)
        }

        var suggestions: [PersonMergeSuggestion] = []
        for group in groups.values where group.count >= 2 {
            let personIDs = Set(group.map(\.personID))
            guard personIDs.count >= 2 else { continue }
            let target = group.max(by: { $0.quality < $1.quality })!.personID
            let sources = Array(personIDs.filter { $0 != target })
            let avgDistance = averageIntraGroupDistance(group)
            let confidence = max(0, min(1, 1 - avgDistance))
            suggestions.append(
                PersonMergeSuggestion(
                    sourcePersonIDs: sources,
                    targetPersonID: target,
                    confidence: confidence,
                    autoApply: confidence >= 0.75 && avgDistance <= PersonIdentityPolicy.matchThresholdHigh
                )
            )
        }
        return suggestions.sorted { $0.confidence > $1.confidence }
    }

    static func runOrganize(
        store: PersonLibraryStore,
        database: PersonLibraryDatabase,
        schemaVersion: Int
    ) throws -> Int {
        let suggestions = try suggestMerges(database: database, schemaVersion: schemaVersion)
        var applied = 0
        for suggestion in suggestions where suggestion.autoApply {
            for source in suggestion.sourcePersonIDs {
                try store.mergePersons(sourceID: source, into: suggestion.targetPersonID)
                applied += 1
            }
        }
        if applied > 0 {
            PersonEmbeddingIndex.shared.rebuild(from: database, schemaVersion: schemaVersion)
        }
        return applied
    }

    // MARK: - Private

    private struct PrototypeNode {
        let personID: UUID
        let faceRecordID: UUID
        let embedding: Data
        let quality: Float
    }

    private static func prototypeNodes(
        database: PersonLibraryDatabase,
        schemaVersion: Int
    ) throws -> [PrototypeNode] {
        var nodes: [PrototypeNode] = []
        let persons = try database.fetchAllPersons()
        for person in persons where person.centroidSchemaVersion == schemaVersion {
            let records = try database.fetchFaceRecords(forPersonID: person.id)
                .filter {
                    !$0.embedding.isEmpty
                        && !$0.portraitSquarePath.isEmpty
                        && $0.embeddingSchemaVersion == schemaVersion
                }
            for record in records {
                nodes.append(
                    PrototypeNode(
                        personID: person.id,
                        faceRecordID: record.id,
                        embedding: PersonCentroidService.normalizeEmbedding(record.embedding),
                        quality: record.qualityScore
                    )
                )
            }
        }
        return nodes
    }

    private static func buildKNNEdges(nodes: [PrototypeNode], k: Int) -> [(Int, Int)] {
        var edges: [(Int, Int)] = []
        for i in 0..<nodes.count {
            let ranked = (0..<nodes.count)
                .filter { $0 != i }
                .map { j -> (Int, Float) in
                    (j, PersonMergeService.cosineDistance(nodes[i].embedding, nodes[j].embedding))
                }
                .sorted { $0.1 < $1.1 }
                .prefix(k)
            for (j, distance) in ranked where distance <= PersonIdentityPolicy.matchThresholdLow {
                edges.append((i, j))
            }
        }
        return edges
    }

    private static func averageIntraGroupDistance(_ group: [PrototypeNode]) -> Float {
        guard group.count >= 2 else { return 1 }
        var sum: Float = 0
        var count = 0
        for i in 0..<group.count {
            for j in (i + 1)..<group.count {
                sum += PersonMergeService.cosineDistance(group[i].embedding, group[j].embedding)
                count += 1
            }
        }
        return count > 0 ? sum / Float(count) : 1
    }
}
