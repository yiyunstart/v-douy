import XCTest
@testable import LocalDouyin

final class SourceEnablementStoreTests: XCTestCase {
    private var store: SourceEnablementStore!
    private let photoKey = "source_enablement_photo_library"
    private let foldersKey = "source_enablement_folders"

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: photoKey)
        UserDefaults.standard.removeObject(forKey: foldersKey)
        store = SourceEnablementStore()
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: photoKey)
        UserDefaults.standard.removeObject(forKey: foldersKey)
        store = nil
        super.tearDown()
    }

    func testPhotoLibraryDefaultsToEnabled() {
        XCTAssertTrue(store.isPhotoLibraryEnabled())
    }

    func testPhotoLibraryPersistsDisabledState() {
        store.setPhotoLibraryEnabled(false)
        XCTAssertFalse(SourceEnablementStore().isPhotoLibraryEnabled())
    }

    func testFolderDefaultsToEnabled() {
        let url = URL(fileURLWithPath: "/tmp/videos")
        XCTAssertTrue(store.isFolderEnabled(url))
    }

    func testFolderPersistsDisabledState() {
        let url = URL(fileURLWithPath: "/tmp/movies")
        store.setFolderEnabled(url, enabled: false)
        XCTAssertFalse(SourceEnablementStore().isFolderEnabled(url))
    }

    func testRemoveFolderClearsStoredState() {
        let url = URL(fileURLWithPath: "/tmp/archive")
        store.setFolderEnabled(url, enabled: false)
        store.removeFolder(url)
        XCTAssertTrue(SourceEnablementStore().isFolderEnabled(url))
    }

    func testPruneFoldersRemovesStaleEntries() {
        let kept = URL(fileURLWithPath: "/tmp/kept")
        let removed = URL(fileURLWithPath: "/tmp/removed")
        store.setFolderEnabled(kept, enabled: false)
        store.setFolderEnabled(removed, enabled: false)

        store.pruneFolders(validURLs: [kept])

        let reloaded = SourceEnablementStore()
        XCTAssertFalse(reloaded.isFolderEnabled(kept))
        XCTAssertTrue(reloaded.isFolderEnabled(removed))
    }
}
