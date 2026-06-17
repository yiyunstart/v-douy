import XCTest
@testable import LocalDouyin

final class PersonCentroidServiceTests: XCTestCase {
    func testRecomputeAveragesMultipleFaces() {
        let personID = UUID()
        let first = makeFace(personID: personID, values: [1, 0])
        let second = makeFace(personID: personID, values: [0, 1])

        let centroid = PersonCentroidService.recompute(
            personID: personID,
            faces: [first, second]
        )

        guard let centroid else {
            return XCTFail("Expected centroid")
        }
        let floats = centroid.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        XCTAssertEqual(floats[0], floats[1], accuracy: 0.0001)
        let magnitude = sqrt(floats.reduce(0) { $0 + $1 * $1 })
        XCTAssertEqual(magnitude, 1, accuracy: 0.0001)
    }

    func testRecomputeUsesSingleFaceWhenOnlyOneExists() {
        let personID = UUID()
        let face = makeFace(personID: personID, values: [1, 0])

        let centroid = PersonCentroidService.recompute(personID: personID, faces: [face])

        XCTAssertEqual(centroid, PersonCentroidService.normalizeEmbedding(face.embedding))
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
            confirmationStatus: .confirmed
        )
    }

    private func makeEmbedding(_ values: [Float]) -> Data {
        var copy = values
        return Data(bytes: &copy, count: copy.count * MemoryLayout<Float>.size)
    }
}
