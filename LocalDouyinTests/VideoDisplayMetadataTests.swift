import XCTest
@testable import LocalDouyin

final class VideoDisplayMetadataTests: XCTestCase {
    func testLandscapeThresholdAtOne() {
        let landscape = VideoDisplayMetadata(displayWidth: 1920, displayHeight: 1080)
        let portrait = VideoDisplayMetadata(displayWidth: 1080, displayHeight: 1920)
        let square = VideoDisplayMetadata(displayWidth: 1000, displayHeight: 1000)

        XCTAssertTrue(landscape.isLandscape)
        XCTAssertFalse(portrait.isLandscape)
        XCTAssertTrue(square.isLandscape)
    }

    func testLandscapeUsesFitPolicies() {
        let landscape = VideoDisplayMetadata(displayWidth: 16, displayHeight: 9)
        XCTAssertEqual(landscape.videoGravity, .resizeAspect)
        XCTAssertEqual(landscape.coverContentMode, .scaleAspectFit)
        XCTAssertEqual(landscape.thumbnailContentMode, .aspectFit)
    }

    func testPortraitUsesFillPolicies() {
        let portrait = VideoDisplayMetadata(displayWidth: 9, displayHeight: 16)
        XCTAssertEqual(portrait.videoGravity, .resizeAspectFill)
        XCTAssertEqual(portrait.coverContentMode, .scaleAspectFill)
        XCTAssertEqual(portrait.thumbnailContentMode, .aspectFill)
    }

    func testMediaItemUsesCachedMetadata() {
        VideoAspectCache.shared.resetForTesting()
        let provider = VideoDisplayMetadataProvider(cache: VideoAspectCache.shared)
        let item = MediaItem(
            id: "cached-item",
            source: .photoLibrary,
            fileURL: nil,
            duration: 10,
            creationDate: nil,
            displayName: nil,
            pixelWidth: 1080,
            pixelHeight: 1920
        )

        VideoAspectCache.shared.store(
            id: item.id,
            metadata: VideoDisplayMetadata(displayWidth: 1920, displayHeight: 1080),
            probed: true
        )

        XCTAssertTrue(provider.metadata(for: item).isLandscape)
    }
}
