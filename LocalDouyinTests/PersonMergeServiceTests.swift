import XCTest
@testable import LocalDouyin

final class PersonMergeServiceTests: XCTestCase {
    func testFindBestPersonMatchWithinThreshold() {
        let embedding = makeEmbedding([1, 0, 0])
        let person = Person(centroidEmbedding: makeEmbedding([0.99, 0.01, 0]))
        let match = PersonMergeService.findBestPersonMatch(embedding: embedding, persons: [person])
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.person.id, person.id)
    }

    func testFindBestPersonMatchRejectsDistantEmbedding() {
        let embedding = makeEmbedding([1, 0, 0])
        let person = Person(centroidEmbedding: makeEmbedding([0, 1, 0]))
        XCTAssertNil(PersonMergeService.findBestPersonMatch(embedding: embedding, persons: [person]))
    }

    func testFindBestPersonMatchUsesPrototypeGallery() {
        let personID = UUID()
        let embedding = makeEmbedding([1, 0, 0])
        let person = Person(id: personID, centroidEmbedding: makeEmbedding([0, 1, 0]))
        let prototypes = [personID: [makeEmbedding([0.98, 0.02, 0])]]

        let match = PersonMergeService.findBestPersonMatch(
            embedding: embedding,
            persons: [person],
            prototypesByPersonID: prototypes
        )

        XCTAssertNotNil(match)
        XCTAssertEqual(match?.person.id, personID)
    }

    func testFindBestPersonMatchRejectsAmbiguousCandidates() {
        let embedding = makeEmbedding([1, 0, 0])
        let personA = Person(centroidEmbedding: makeEmbedding([0.9, 0.1, 0]))
        let personB = Person(centroidEmbedding: makeEmbedding([0.88, 0.12, 0]))

        XCTAssertNil(
            PersonMergeService.findBestPersonMatch(
                embedding: embedding,
                persons: [personA, personB]
            )
        )
    }

    private func makeEmbedding(_ values: [Float]) -> Data {
        var copy = values
        return Data(bytes: &copy, count: copy.count * MemoryLayout<Float>.size)
    }
}
