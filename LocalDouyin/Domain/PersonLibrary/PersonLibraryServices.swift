import Foundation

// MARK: - Constants

enum PersonLibraryConstants {
    static var matchThreshold: Float { PersonLibraryPreferences.matchThreshold }
    static var ambiguousMatchMargin: Float { PersonLibraryPreferences.ambiguousMatchMargin }
    static var matchPrototypeLimit: Int { PersonLibraryPreferences.matchPrototypeLimit }
}

// MARK: - Placeholder Name

enum PlaceholderNameGenerator {
    private static let adjectives = [
        "海边", "阳光", "温柔", "活泼", "安静", "爱笑", "机灵", "憨厚",
        "帅气", "可爱", "开朗", "沉稳", "俏皮", "元气", "暖心", "爽朗",
    ]

    private static let roles = [
        "小伙伴", "小太阳", "老朋友", "主角", "嘉宾", "达人", "选手",
        "观众", "队友", "搭档", "伙伴", "朋友", "熟人", "常客", "访客",
    ]

    /// 由 Person UUID 稳定生成，永不使用序号名。
    static func name(for personID: UUID) -> String {
        let seed = stableHash(personID.uuidString)
        let adj = adjectives[seed % adjectives.count]
        let role = roles[(seed / adjectives.count) % roles.count]
        return "\(adj)的\(role)"
    }

    private static func stableHash(_ string: String) -> Int {
        var hash = 5381
        for byte in string.utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(byte)
        }
        return abs(hash)
    }
}

// MARK: - Centroid

enum PersonCentroidService {
    /// 仅 `confirmed` 脸参与质心；若无 confirmed 则用 quality 最高的 proposed 作临时质心。
    static func recompute(
        personID: UUID,
        faces: [FaceRecord]
    ) -> Data? {
        let confirmed = faces
            .filter { $0.personID == personID && $0.confirmationStatus == .confirmed }
            .map(\.embedding)
            .filter { !$0.isEmpty }

        if let first = confirmed.first {
            if confirmed.count == 1 {
                return normalizeEmbedding(first)
            }
            let sum = confirmed.dropFirst().reduce(normalizeEmbedding(first)) { partial, next in
                addEmbeddings(partial, normalizeEmbedding(next))
            }
            return normalizeEmbedding(sum)
        }

        let proposed = faces
            .filter { $0.personID == personID && $0.confirmationStatus == .proposed && !$0.embedding.isEmpty }
        guard let bestProposed = proposed.max(by: { $0.qualityScore < $1.qualityScore }) else {
            return nil
        }
        return normalizeEmbedding(bestProposed.embedding)
    }

    static func normalizeEmbedding(_ data: Data) -> Data {
        let floats = data.withUnsafeBytes { buffer in
            Array(buffer.bindMemory(to: Float.self))
        }
        guard !floats.isEmpty else { return data }

        let norm = sqrt(floats.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return data }

        var normalized = floats.map { $0 / norm }
        return Data(bytes: &normalized, count: normalized.count * MemoryLayout<Float>.size)
    }

    private static func addEmbeddings(_ lhs: Data, _ rhs: Data) -> Data {
        let left = lhs.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let right = rhs.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let count = min(left.count, right.count)
        guard count > 0 else { return lhs }

        var sum = (0..<count).map { left[$0] + right[$0] }
        return Data(bytes: &sum, count: sum.count * MemoryLayout<Float>.size)
    }
}

// MARK: - Merge

enum PersonMergeService {
    struct MatchResult {
        let person: Person
        let distance: Float
    }

    /// 在所有 Person 上找最佳匹配：质心 + 已有脸图原型取最小距离。
    static func findBestPersonMatch(
        embedding: Data,
        persons: [Person],
        prototypesByPersonID: [UUID: [Data]] = [:]
    ) -> MatchResult? {
        let normalized = PersonCentroidService.normalizeEmbedding(embedding)
        var ranked: [MatchResult] = []

        for person in persons {
            guard let distance = distanceToPerson(
                embedding: normalized,
                person: person,
                prototypes: prototypesByPersonID[person.id] ?? []
            ) else {
                continue
            }

            if distance <= PersonLibraryConstants.matchThreshold {
                ranked.append(MatchResult(person: person, distance: distance))
            }
        }

        ranked.sort { $0.distance < $1.distance }
        guard let best = ranked.first else { return nil }

        if ranked.count >= 2 {
            let margin = PersonLibraryConstants.ambiguousMatchMargin
            if margin > 0 {
                let gap = ranked[1].distance - best.distance
                if gap < margin {
                    return nil
                }
            }
        }

        return best
    }

    static func distanceToPerson(
        embedding normalized: Data,
        person: Person,
        prototypes: [Data]
    ) -> Float? {
        var distances: [Float] = []

        if !person.centroidEmbedding.isEmpty {
            distances.append(cosineDistance(normalized, person.centroidEmbedding))
        }

        let sortedPrototypes = prototypes
            .filter { !$0.isEmpty }
            .prefix(PersonLibraryConstants.matchPrototypeLimit)

        for prototype in sortedPrototypes {
            let normalizedPrototype = PersonCentroidService.normalizeEmbedding(prototype)
            distances.append(cosineDistance(normalized, normalizedPrototype))
        }

        return distances.min()
    }

    static func cosineDistance(_ lhs: Data, _ rhs: Data) -> Float {
        guard lhs.count == rhs.count, lhs.count >= MemoryLayout<Float>.size else {
            return .greatestFiniteMagnitude
        }
        let count = lhs.count / MemoryLayout<Float>.size
        guard count > 0 else { return .greatestFiniteMagnitude }

        var dot: Float = 0
        lhs.withUnsafeBytes { leftBuffer in
            rhs.withUnsafeBytes { rightBuffer in
                let left = leftBuffer.bindMemory(to: Float.self)
                let right = rightBuffer.bindMemory(to: Float.self)
                for index in 0..<count {
                    dot += left[index] * right[index]
                }
            }
        }
        return max(0, 1 - dot)
    }

}

// MARK: - Portrait Archive

enum PersonPortraitArchive {
    enum Decision: Equatable {
        case accepted
        case rejectedLowQuality
        case replaced(worstID: UUID)
    }

    /// 评估候选脸是否应占用 portrait 槽位（最多 9 张）。
    static func considerPortrait(
        candidateQuality: Float,
        existingRecords: [FaceRecord]
    ) -> (shouldPersist: Bool, evictRecordID: UUID?) {
        let portraits = existingRecords.filter { !$0.portraitSquarePath.isEmpty }

        if portraits.count < PersonPortraitPolicy.maxPortraitsPerPerson {
            return (true, nil)
        }

        guard let worst = portraits.min(by: { $0.qualityScore < $1.qualityScore }),
              !worst.isAvatarLocked,
              candidateQuality > worst.qualityScore else {
            return (false, nil)
        }

        return (true, worst.id)
    }
}
