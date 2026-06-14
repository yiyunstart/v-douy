import XCTest
@testable import LocalDouyin

final class ContentSafetyNestedBoxFilterTests: XCTestCase {
    func testSuppressesInnerBoxWhenMostlyContained() {
        let outer = NsfwDetection(
            label: "FEMALE_BREAST_EXPOSED",
            confidence: 0.8,
            box: NormalizedRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        )
        let inner = NsfwDetection(
            label: "FACE_FEMALE",
            confidence: 0.9,
            box: NormalizedRect(x: 0.35, y: 0.45, width: 0.1, height: 0.1)
        )

        let filtered = ContentSafetyNestedBoxFilter.filter([inner, outer])

        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered.first?.label, outer.label)
    }

    func testKeepsSiblingBoxesThatDoNotContainEachOther() {
        let left = NsfwDetection(
            label: "FEMALE_BREAST_EXPOSED",
            confidence: 0.8,
            box: NormalizedRect(x: 0.1, y: 0.2, width: 0.2, height: 0.2)
        )
        let right = NsfwDetection(
            label: "FEMALE_BREAST_EXPOSED",
            confidence: 0.75,
            box: NormalizedRect(x: 0.6, y: 0.2, width: 0.2, height: 0.2)
        )

        let filtered = ContentSafetyNestedBoxFilter.filter([left, right])

        XCTAssertEqual(filtered.count, 2)
    }

    func testSuppressesWhenInnerCenterIsInsideOuterBox() {
        let outer = NsfwDetection(
            label: "FEMALE_BREAST_EXPOSED",
            confidence: 0.8,
            box: NormalizedRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        )
        let inner = NsfwDetection(
            label: "FACE_FEMALE",
            confidence: 0.9,
            box: NormalizedRect(x: 0.58, y: 0.58, width: 0.18, height: 0.18)
        )

        let filtered = ContentSafetyNestedBoxFilter.filter([inner, outer])

        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered.first?.label, outer.label)
    }

    func testSuppressesWhenInnerDisplayCircleFitsInsideOuterCircle() {
        let outer = NsfwDetection(
            label: "FEMALE_BREAST_EXPOSED",
            confidence: 0.8,
            box: NormalizedRect(x: 0.1, y: 0.1, width: 0.7, height: 0.7)
        )
        let inner = NsfwDetection(
            label: "BELLY_EXPOSED",
            confidence: 0.75,
            box: NormalizedRect(x: 0.48, y: 0.48, width: 0.24, height: 0.24)
        )

        XCTAssertTrue(
            ContentSafetyNestedBoxFilter.isNormalizedCircleContained(
                inner: inner.box,
                in: outer.box,
                scale: 1
            )
        )

        let filtered = ContentSafetyNestedBoxFilter.filter([inner, outer])

        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered.first?.label, outer.label)
    }
}
