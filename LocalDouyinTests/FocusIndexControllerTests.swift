import UIKit
import XCTest
@testable import LocalDouyin

final class FocusIndexControllerTests: XCTestCase {
    func testSettledIndexRoundsToNearestPage() {
        let controller = FocusIndexController()
        controller.itemCountProvider = { 10 }

        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        scrollView.contentSize = CGSize(width: 320, height: 6400)
        scrollView.contentOffset = CGPoint(x: 0, y: 640 * 2 + 300)

        XCTAssertEqual(controller.settledIndex(for: scrollView), 2)
    }

    func testDominantIndexUsesHysteresis() {
        let controller = FocusIndexController()
        controller.reset(to: 1)
        controller.itemCountProvider = { 5 }

        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        scrollView.contentSize = CGSize(width: 320, height: 3200)
        scrollView.contentOffset = CGPoint(x: 0, y: 640 + 200)

        XCTAssertEqual(controller.dominantIndex(for: scrollView), 1)

        scrollView.contentOffset = CGPoint(x: 0, y: 640 + 400)
        XCTAssertEqual(controller.dominantIndex(for: scrollView), 2)
    }
}
