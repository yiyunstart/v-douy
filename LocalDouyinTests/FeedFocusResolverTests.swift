import XCTest
@testable import LocalDouyin

final class FeedFocusResolverTests: XCTestCase {
    private func item(id: String) -> MediaItem {
        MediaItem(
            id: id,
            source: .fileSystem,
            fileURL: URL(fileURLWithPath: "/tmp/\(id).mp4"),
            duration: 1,
            creationDate: nil,
            displayName: id
        )
    }

    func testResetToStartReturnsZero() {
        let items = [item(id: "a"), item(id: "b")]
        let index = FeedFocusResolver.targetIndex(
            previousFocusedID: "b",
            previousIndex: 1,
            items: items,
            resetToStart: true
        )
        XCTAssertEqual(index, 0)
    }

    func testPreservesFocusedItemByID() {
        let items = [item(id: "a"), item(id: "b"), item(id: "c")]
        let index = FeedFocusResolver.targetIndex(
            previousFocusedID: "c",
            previousIndex: 0,
            items: items,
            resetToStart: false
        )
        XCTAssertEqual(index, 2)
    }

    func testClampsPreviousIndexWhenItemRemoved() {
        let items = [item(id: "a"), item(id: "b")]
        let index = FeedFocusResolver.targetIndex(
            previousFocusedID: "missing",
            previousIndex: 5,
            items: items,
            resetToStart: false
        )
        XCTAssertEqual(index, 1)
    }
}
