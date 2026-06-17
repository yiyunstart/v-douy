import Foundation

/// v2 跨视频身份裁决：Top-K 召回 + 精确 rerank + 二段阈值。
enum PersonIdentityResolver {
    static func resolve(embedding: Data, quality: Float) -> PersonIdentityDecision {
        let normalized = PersonCentroidService.normalizeEmbedding(embedding)
        let ranked = PersonEmbeddingIndex.shared.rankedCandidates(embedding: normalized, quality: quality)
        return decision(from: ranked)
    }

    static func resolve(
        embedding: Data,
        quality: Float,
        persons: [Person],
        prototypesByPersonID: [UUID: [Data]]
    ) -> PersonIdentityDecision {
        if PersonEmbeddingIndex.shared.vectorCount > 0 {
            return resolve(embedding: embedding, quality: quality)
        }

        let normalized = PersonCentroidService.normalizeEmbedding(embedding)
        let lambda = PersonIdentityPolicy.rerankQualityLambda
        var results: [PersonIdentityCandidate] = []

        for person in persons {
            guard let distance = PersonMergeService.distanceToPerson(
                embedding: normalized,
                person: person,
                prototypes: prototypesByPersonID[person.id] ?? []
            ) else { continue }
            results.append(
                PersonIdentityCandidate(
                    personID: person.id,
                    effectiveDistance: distance - lambda * quality,
                    exactDistance: distance
                )
            )
        }

        let ranked = results
            .sorted { $0.effectiveDistance < $1.effectiveDistance }
            .prefix(PersonIdentityPolicy.searchTopK)
        return decision(from: Array(ranked))
    }

    private static func decision(from ranked: [PersonIdentityCandidate]) -> PersonIdentityDecision {
        guard let best = ranked.first else { return .createNew }

        if ranked.count >= 2 {
            let margin = PersonIdentityPolicy.ambiguousMatchMargin
            if margin > 0 {
                let gap = ranked[1].effectiveDistance - best.effectiveDistance
                if gap < margin {
                    return .assignExisting(personID: best.personID, status: .confirmed)
                }
            }
        }

        if best.effectiveDistance <= PersonIdentityPolicy.matchThresholdHigh {
            return .assignExisting(personID: best.personID, status: .confirmed)
        }
        if best.effectiveDistance <= PersonIdentityPolicy.matchThresholdLow {
            return .assignExisting(personID: best.personID, status: .confirmed)
        }
        return .createNew
    }
}
