import XCTest
@testable import LocalDouyin

final class PlayHistoryStoreTests: XCTestCase {
    func testMarkPlayedAndLookup() {
        let item = MediaItem(
            id: "test-played-id",
            source: .fileSystem,
            fileURL: URL(fileURLWithPath: "/tmp/a.mp4"),
            duration: 10,
            creationDate: Date(),
            displayName: "a"
        )

        XCTAssertFalse(PlayHistoryStore.shared.hasPlayed(item))
        PlayHistoryStore.shared.markPlayed(item)
        XCTAssertTrue(PlayHistoryStore.shared.hasPlayed(item))
    }

    func testWeightedRandomOrderPreservesAllItems() {
        let items = (0..<8).map { index in
            MediaItem(
                id: "weighted-\(index)",
                source: .fileSystem,
                fileURL: URL(fileURLWithPath: "/tmp/\(index).mp4"),
                duration: 10,
                creationDate: Date(),
                displayName: "\(index)"
            )
        }

        let ordered = PlayHistoryStore.shared.weightedRandomOrder(items)
        XCTAssertEqual(Set(ordered.map(\.id)), Set(items.map(\.id)))
    }
}
