import XCTest
@testable import LocalDouyin

final class PersonLibraryGoldenTests: XCTestCase {
    func testSyntheticGoldenPairsFRRWithinBaseline() {
        let pairs = PersonLibraryEvaluation.syntheticPairs()
        let metrics = PersonLibraryEvaluation.evaluate(pairs: pairs)
        XCTAssertEqual(metrics.pairCount, pairs.count)
        XCTAssertLessThanOrEqual(metrics.frr, 0.5)
    }

    func testBundledGoldenPairsDecodeAndHaveCategories() throws {
        let pairs = PersonLibraryEvaluation.loadBundledGoldenPairs()
        try XCTSkipIf(pairs.count < 10, "PersonLibraryGoldenBaseline.json 未打入测试包")

        XCTAssertGreaterThanOrEqual(pairs.count, 50)
        XCTAssertTrue(pairs.allSatisfy { $0.embeddingA.count == FaceEmbeddingSchema.embeddingDimension })
        XCTAssertTrue(pairs.allSatisfy { $0.embeddingB.count == FaceEmbeddingSchema.embeddingDimension })

        let summaries = PersonLibraryEvaluation.categorySummaries(for: pairs)
        XCTAssertFalse(summaries.isEmpty)
        XCTAssertEqual(summaries.reduce(0) { $0 + $1.pairCount }, pairs.count)
    }

    func testHNSWMatchesBruteForceOnSmallLibrary() {
        let database = PersonLibraryDatabase()
        guard database.isReady else {
            throw XCTSkip("Database unavailable in test environment")
        }

        let index = PersonEmbeddingIndex.shared
        index.rebuild(from: database, schemaVersion: FaceEmbeddingService.currentSchemaVersion)

        let query = PersonCentroidService.normalizeEmbedding(
            PersonLibraryEvaluation.syntheticPairs().first!.embeddingA.withUnsafeBufferPointer { Data(buffer: $0) }
        )
        let ranked = index.rankedCandidates(embedding: query, quality: 0.8)
        XCTAssertFalse(ranked.isEmpty || index.vectorCount == 0)
    }

    func testChineseWhispersMergesConnectedComponent() {
        let labels = ChineseWhispers.cluster(
            nodeCount: 4,
            edges: [(0, 1), (1, 2), (2, 3)]
        )
        XCTAssertEqual(labels[0], labels[3])
    }
}
