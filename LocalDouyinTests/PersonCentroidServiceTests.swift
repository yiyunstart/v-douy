import XCTest
@testable import LocalDouyin

final class PersonCentroidServiceTests: XCTestCase {
    func testRecomputeUsesOnlyConfirmedFaces() {
        let personID = UUID()
        let confirmed = makeFace(personID: personID, values: [1, 0], status: .confirmed)
        let proposed = makeFace(personID: personID, values: [0, 1], status: .proposed)

        let centroid = PersonCentroidService.recompute(
            personID: personID,
            faces: [confirmed, proposed]
        )

        XCTAssertEqual(centroid, PersonCentroidService.normalizeEmbedding(confirmed.embedding))
    }

    func testRecomputeFallsBackToBestProposedWhenNoConfirmed() {
        let personID = UUID()
        let low = makeFace(personID: personID, values: [1, 0], status: .proposed, quality: 0.2)
        let high = makeFace(personID: personID, values: [0, 1], status: .proposed, quality: 0.9)

        let centroid = PersonCentroidService.recompute(personID: personID, faces: [low, high])

        XCTAssertEqual(centroid, PersonCentroidService.normalizeEmbedding(high.embedding))
    }

    func testRecomputeReturnsNilWhenNoFaces() {
        let personID = UUID()
        XCTAssertNil(PersonCentroidService.recompute(personID: personID, faces: []))
    }

    func testNormalizeEmbeddingProducesUnitVector() {
        let data = makeEmbedding([3, 4])
        let normalized = PersonCentroidService.normalizeEmbedding(data)
        let floats = normalized.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }

        let magnitude = sqrt(floats.reduce(0) { $0 + $1 * $1 })
        XCTAssertEqual(magnitude, 1, accuracy: 0.0001)
    }

    private func makeFace(
        personID: UUID,
        values: [Float],
        status: FaceConfirmationStatus,
        quality: Float = 1
    ) -> FaceRecord {
        FaceRecord(
            mediaItemID: "media",
            timestamp: 0,
            faceBoundingBox: NormalizedRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2),
            portraitSquarePath: "",
            portraitPixelSize: 0,
            embedding: makeEmbedding(values),
            qualityScore: quality,
            personID: personID,
            confirmationStatus: status
        )
    }

    private func makeEmbedding(_ values: [Float]) -> Data {
        var copy = values
        return Data(bytes: &copy, count: copy.count * MemoryLayout<Float>.size)
    }
}
