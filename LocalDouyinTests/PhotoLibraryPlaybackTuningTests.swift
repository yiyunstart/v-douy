import CoreGraphics
import XCTest
@testable import LocalDouyin

final class PhotoLibraryPlaybackTuningTests: XCTestCase {
    func testShouldDownscale4KLandscape() {
        XCTAssertTrue(PhotoLibraryPlaybackTuning.shouldDownscaleForFeed(width: 3840, height: 2160))
    }

    func testShouldNotDownscale1080p() {
        XCTAssertFalse(PhotoLibraryPlaybackTuning.shouldDownscaleForFeed(width: 1920, height: 1080))
    }

    func testPreferredResolutionScalesLongEdgeTo1920() {
        let target = PhotoLibraryPlaybackTuning.preferredMaximumResolution(width: 3840, height: 2160)
        XCTAssertNotNil(target)
        XCTAssertEqual(max(target!.width, target!.height), PhotoLibraryPlaybackTuning.feedMaxLongEdge, accuracy: 1)
    }
}
