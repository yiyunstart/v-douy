import XCTest
@testable import LocalDouyin

final class PersonPortraitArchiveTests: XCTestCase {
    func testAcceptsPortraitWhenUnderLimit() {
        let decision = PersonPortraitArchive.considerPortrait(
            candidateQuality: 0.8,
            existingRecords: []
        )
        XCTAssertTrue(decision.shouldPersist)
        XCTAssertNil(decision.evictRecordID)
    }

    func testReplacesWorstPortraitWhenFull() {
        let personID = UUID()
        let worstID = UUID()
        let existing = [
            makeRecord(id: worstID, personID: personID, quality: 0.2),
            makeRecord(id: UUID(), personID: personID, quality: 0.9),
        ]

        let decision = PersonPortraitArchive.considerPortrait(
            candidateQuality: 0.95,
            existingRecords: fillToNine(existing: existing, personID: personID)
        )

        XCTAssertTrue(decision.shouldPersist)
        XCTAssertEqual(decision.evictRecordID, worstID)
    }

    func testRejectsLowQualityWhenFull() {
        let personID = UUID()
        let existing = (0..<9).map { index in
            makeRecord(id: UUID(), personID: personID, quality: Float(index) / 10 + 0.1)
        }

        let decision = PersonPortraitArchive.considerPortrait(
            candidateQuality: 0.05,
            existingRecords: existing
        )

        XCTAssertFalse(decision.shouldPersist)
    }

    private func fillToNine(existing: [FaceRecord], personID: UUID) -> [FaceRecord] {
        var records = existing
        while records.count < 9 {
            records.append(makeRecord(id: UUID(), personID: personID, quality: 0.5))
        }
        return records
    }

    private func makeRecord(id: UUID, personID: UUID, quality: Float) -> FaceRecord {
        FaceRecord(
            id: id,
            mediaItemID: "media",
            timestamp: 0,
            faceBoundingBox: NormalizedRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2),
            portraitSquarePath: "/tmp/\(id.uuidString).jpg",
            portraitPixelSize: 512,
            embedding: Data(),
            qualityScore: quality,
            personID: personID
        )
    }
}
