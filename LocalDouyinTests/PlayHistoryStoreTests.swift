import XCTest
@testable import LocalDouyin

final class PlayHistoryStoreTests: XCTestCase {
    private func makeItem(id: String) -> MediaItem {
        MediaItem(
            id: id,
            source: .fileSystem,
            fileURL: URL(fileURLWithPath: "/tmp/\(id).mp4"),
            duration: 10,
            creationDate: Date(),
            displayName: id
        )
    }

    override func tearDown() {
        PlayHistoryStore.shared.clearAllPlayed()
        super.tearDown()
    }

    func testMarkPlayedAndLookup() {
        let item = makeItem(id: "test-played-id")

        XCTAssertFalse(PlayHistoryStore.shared.hasPlayed(item))
        PlayHistoryStore.shared.markPlayed(item)
        XCTAssertTrue(PlayHistoryStore.shared.hasPlayed(item))
    }

    func testWeightedRandomOrderPreservesAllItems() {
        let items = (0..<8).map { makeItem(id: "weighted-\($0)") }

        let ordered = PlayHistoryStore.shared.weightedRandomOrder(items)

        XCTAssertEqual(Set(ordered.map(\.id)), Set(items.map(\.id)))
    }

    func testWeightedRandomOrderIncludesPlayedItems() {
        let items = (0..<6).map { makeItem(id: "item-\($0)") }
        PlayHistoryStore.shared.markPlayed(makeItem(id: "item-1"))
        PlayHistoryStore.shared.markPlayed(makeItem(id: "item-4"))

        let ordered = PlayHistoryStore.shared.weightedRandomOrder(items)

        XCTAssertEqual(Set(ordered.map(\.id)), Set(items.map(\.id)))
    }

    func testWeightedRandomOrderStartsNewRoundWhenAllPlayed() {
        let items = (0..<3).map { makeItem(id: "round-\($0)") }
        items.forEach { PlayHistoryStore.shared.markPlayed($0) }

        let ordered = PlayHistoryStore.shared.weightedRandomOrder(items)

        XCTAssertEqual(Set(ordered.map(\.id)), Set(items.map(\.id)))
        XCTAssertTrue(items.allSatisfy { !PlayHistoryStore.shared.hasPlayed($0) })
    }

    func testFreshShuffleClearsHistoryAndPreservesAllItems() {
        let items = (0..<5).map { makeItem(id: "fresh-\($0)") }
        items.forEach { PlayHistoryStore.shared.markPlayed($0) }

        let ordered = PlayHistoryStore.shared.freshShuffle(items)

        XCTAssertEqual(Set(ordered.map(\.id)), Set(items.map(\.id)))
        XCTAssertTrue(items.allSatisfy { !PlayHistoryStore.shared.hasPlayed($0) })
    }
}
