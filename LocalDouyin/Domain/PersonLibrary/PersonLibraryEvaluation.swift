import Foundation

struct PersonLibraryEvaluationMetrics: Codable, Equatable, Sendable {
    let far: Float
    let frr: Float
    let ambiguousRate: Float
    let pairCount: Int
    let evaluatedAt: Date
}

/// M5：黄金集 FAR/FRR 评测（合成向量 + 可选磁盘 golden.json）。
enum PersonLibraryEvaluation {
    struct GoldenPair: Codable, Sendable {
        let id: String?
        let category: String?
        let note: String?
        let embeddingA: [Float]
        let embeddingB: [Float]
        let label: String // "same" | "different"

        init(
            id: String? = nil,
            category: String? = nil,
            note: String? = nil,
            embeddingA: [Float],
            embeddingB: [Float],
            label: String
        ) {
            self.id = id
            self.category = category
            self.note = note
            self.embeddingA = embeddingA
            self.embeddingB = embeddingB
            self.label = label
        }
    }

    struct GoldenCategorySummary: Sendable {
        let category: String
        let pairCount: Int
        let sameCount: Int
        let differentCount: Int
    }

    static func categorySummaries(for pairs: [GoldenPair]) -> [GoldenCategorySummary] {
        let grouped = Dictionary(grouping: pairs) { $0.category ?? "uncategorized" }
        return grouped.keys.sorted().map { category in
            let items = grouped[category] ?? []
            return GoldenCategorySummary(
                category: category,
                pairCount: items.count,
                sameCount: items.filter { $0.label == "same" }.count,
                differentCount: items.filter { $0.label == "different" }.count
            )
        }
    }

    static func evaluate(pairs: [GoldenPair]) -> PersonLibraryEvaluationMetrics {
        guard !pairs.isEmpty else {
            return PersonLibraryEvaluationMetrics(
                far: 0,
                frr: 0,
                ambiguousRate: 0,
                pairCount: 0,
                evaluatedAt: Date()
            )
        }

        var falseAccept = 0
        var falseReject = 0
        var ambiguous = 0
        var sameCount = 0
        var diffCount = 0

        for pair in pairs {
            let dataA = embeddingData(pair.embeddingA)
            let dataB = embeddingData(pair.embeddingB)
            let distance = PersonMergeService.cosineDistance(dataA, dataB)
            let isSame = pair.label == "same"
            if isSame { sameCount += 1 } else { diffCount += 1 }

            let ambiguousGap: Float = 0
            _ = ambiguousGap

            if isSame {
                if distance > PersonIdentityPolicy.matchThresholdLow {
                    falseReject += 1
                } else if distance > PersonIdentityPolicy.matchThresholdHigh {
                    ambiguous += 1
                }
            } else {
                if distance <= PersonIdentityPolicy.matchThresholdHigh {
                    falseAccept += 1
                } else if distance <= PersonIdentityPolicy.matchThresholdLow {
                    ambiguous += 1
                }
            }
        }

        let far = diffCount > 0 ? Float(falseAccept) / Float(diffCount) : 0
        let frr = sameCount > 0 ? Float(falseReject) / Float(sameCount) : 0
        let ambiguousRate = Float(ambiguous) / Float(pairs.count)

        return PersonLibraryEvaluationMetrics(
            far: far,
            frr: frr,
            ambiguousRate: ambiguousRate,
            pairCount: pairs.count,
            evaluatedAt: Date()
        )
    }

    static func loadBundledGoldenPairs() -> [GoldenPair] {
        guard let url = Bundle.main.url(forResource: "PersonLibraryGoldenBaseline", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let pairs = try? JSONDecoder().decode([GoldenPair].self, from: data) else {
            return syntheticPairs()
        }
        return pairs
    }

    static func syntheticPairs() -> [GoldenPair] {
        let base = normalizedVector(seed: 1)
        let near = perturb(base, scale: 0.05, seed: 2)
        let far = normalizedVector(seed: 99)
        return [
            GoldenPair(embeddingA: base, embeddingB: near, label: "same"),
            GoldenPair(embeddingA: base, embeddingB: far, label: "different"),
        ]
    }

    private static func embeddingData(_ floats: [Float]) -> Data {
        PersonCentroidService.normalizeEmbedding(Data(copyingBuffer: floats, count: floats.count))
    }

    private static func normalizedVector(seed: Int) -> [Float] {
        var values = (0..<FaceEmbeddingSchema.embeddingDimension).map { index -> Float in
            let x = sin(Float(seed * 17 + index)) * 0.5 + 0.5
            return x
        }
        let norm = sqrt(values.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return values }
        return values.map { $0 / norm }
    }

    private static func perturb(_ vector: [Float], scale: Float, seed: Int) -> [Float] {
        let noise = normalizedVector(seed: seed).map { $0 * scale }
        let combined = zip(vector, noise).map(+)
        let norm = sqrt(combined.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return combined }
        return combined.map { $0 / norm }
    }
}

private extension Data {
    init(copyingBuffer buffer: [Float], count: Int) {
        self = buffer.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}
