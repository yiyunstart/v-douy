import XCTest
@testable import LocalDouyin

final class FeedLayoutTests: XCTestCase {
    func testSnapTargetPageSlowSwipeRoundsToNearest() {
        XCTAssertEqual(
            FeedScrollTuning.snapTargetPage(
                currentOffsetY: 640 * 2 + 100,
                pageHeight: 640,
                velocityY: 0.1,
                itemCount: 10
            ),
            2
        )
    }

    func testSnapTargetPageFastUpSwipeAdvances() {
        XCTAssertEqual(
            FeedScrollTuning.snapTargetPage(
                currentOffsetY: 640 * 2 + 100,
                pageHeight: 640,
                velocityY: 0.5,
                itemCount: 10
            ),
            3
        )
    }

    func testSnapTargetPageFastDownSwipeRetreats() {
        XCTAssertEqual(
            FeedScrollTuning.snapTargetPage(
                currentOffsetY: 640 * 2 + 500,
                pageHeight: 640,
                velocityY: -0.5,
                itemCount: 10
            ),
            2
        )
    }

    func testSnapTargetPageClampsToBounds() {
        XCTAssertEqual(
            FeedScrollTuning.snapTargetPage(
                currentOffsetY: 0,
                pageHeight: 640,
                velocityY: -1,
                itemCount: 5
            ),
            0
        )
        XCTAssertEqual(
            FeedScrollTuning.snapTargetPage(
                currentOffsetY: 640 * 4,
                pageHeight: 640,
                velocityY: 1,
                itemCount: 5
            ),
            4
        )
    }

    func testDominantIndexUsesConfiguredThreshold() {
        XCTAssertEqual(
            FeedScrollTuning.dominantIndex(pageOffset: 1.4, anchoredTo: 1, itemCount: 8),
            1
        )
        XCTAssertEqual(
            FeedScrollTuning.dominantIndex(pageOffset: 1.6, anchoredTo: 1, itemCount: 8),
            2
        )
        XCTAssertEqual(
            FeedScrollTuning.dominantIndex(pageOffset: 0.4, anchoredTo: 1, itemCount: 8),
            0
        )
    }
}
