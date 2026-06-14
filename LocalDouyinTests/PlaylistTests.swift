import XCTest
@testable import LocalDouyin

final class PlaylistTests: XCTestCase {
    func testNameAscendingSort() {
        let items = [
            MediaItem(id: "b", source: .fileSystem, fileURL: nil, duration: 1, creationDate: nil, displayName: "Beta"),
            MediaItem(id: "a", source: .fileSystem, fileURL: nil, duration: 1, creationDate: nil, displayName: "Alpha"),
        ]

        var playlist = Playlist(items: items, sortOrder: .nameAscending)
        playlist.applySort()

        XCTAssertEqual(playlist.items.map(\.id), ["a", "b"])
    }
}
