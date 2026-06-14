import AVFoundation
import CoreGraphics
import XCTest
@testable import LocalDouyin

final class BodyPoseCoordinateMapperTests: XCTestCase {
    private let phoneView = CGSize(width: 390, height: 844)
    private let portraitVideo = CGSize(width: 1080, height: 1920)
    private let landscapeVideo = CGSize(width: 1920, height: 1080)

    func testPortraitFillMapsCenterBoxToViewCenter() {
        let metadata = VideoDisplayMetadata(displayWidth: 1080, displayHeight: 1920)
        let normalized = NormalizedRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)
        let rect = BodyPoseCoordinateMapper.viewRect(
            for: normalized,
            videoSize: portraitVideo,
            viewSize: phoneView,
            metadata: metadata
        )

        let viewCenter = CGPoint(x: phoneView.width / 2, y: phoneView.height / 2)
        let rectCenter = CGPoint(x: rect.midX, y: rect.midY)
        XCTAssertEqual(rectCenter.x, viewCenter.x, accuracy: 2)
        XCTAssertEqual(rectCenter.y, viewCenter.y, accuracy: 2)
    }

    func testPortraitFillDisplayRectMatchesPlayerLayerFill() {
        let metadata = VideoDisplayMetadata(displayWidth: 1080, displayHeight: 1920)
        let displayRect = BodyPoseCoordinateMapper.videoDisplayRect(
            viewSize: phoneView,
            videoSize: portraitVideo,
            videoGravity: metadata.videoGravity
        )

        XCTAssertEqual(metadata.videoGravity, .resizeAspectFill)
        XCTAssertGreaterThan(displayRect.height, phoneView.height)
        XCTAssertEqual(displayRect.width, phoneView.width, accuracy: 0.5)
        XCTAssertLessThan(displayRect.minY, 0)
    }

    func testLandscapeFitMapsToLetterboxedRegion() {
        let metadata = VideoDisplayMetadata(displayWidth: 1920, displayHeight: 1080)
        let normalized = NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        let rect = BodyPoseCoordinateMapper.viewRect(
            for: normalized,
            videoSize: landscapeVideo,
            viewSize: phoneView,
            metadata: metadata
        )
        let displayRect = BodyPoseCoordinateMapper.videoDisplayRect(
            viewSize: phoneView,
            videoSize: landscapeVideo,
            videoGravity: metadata.videoGravity
        )

        XCTAssertEqual(metadata.videoGravity, .resizeAspect)
        XCTAssertLessThan(displayRect.height, phoneView.height)
        XCTAssertTrue(displayRect.contains(rect))
    }

    func testVisibleIntersectionSkipsOffscreenBoxes() {
        let metadata = VideoDisplayMetadata(displayWidth: 1080, displayHeight: 1920)
        let offscreen = NormalizedRect(x: 0.02, y: 0.92, width: 0.08, height: 0.07)
        let visible = NormalizedRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)

        let offscreenIntersection = BodyPoseCoordinateMapper.visibleIntersection(
            for: offscreen,
            videoSize: portraitVideo,
            viewSize: phoneView,
            metadata: metadata
        )
        let visibleIntersection = BodyPoseCoordinateMapper.visibleIntersection(
            for: visible,
            videoSize: portraitVideo,
            viewSize: phoneView,
            metadata: metadata
        )

        XCTAssertLessThan(offscreenIntersection.width * offscreenIntersection.height, 4)
        XCTAssertGreaterThan(visibleIntersection.width * visibleIntersection.height, 100)
    }

    func testDownsampledFrameKeepsAspectMapping() {
        let metadata = VideoDisplayMetadata(displayWidth: 1080, displayHeight: 1920)
        let sampledFrame = CGSize(width: 405, height: 720)
        let normalized = NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)

        let full = BodyPoseCoordinateMapper.viewRect(
            for: normalized,
            videoSize: portraitVideo,
            viewSize: phoneView,
            metadata: metadata
        )
        let sampled = BodyPoseCoordinateMapper.viewRect(
            for: normalized,
            videoSize: sampledFrame,
            viewSize: phoneView,
            metadata: metadata
        )

        XCTAssertEqual(full.origin.x, sampled.origin.x, accuracy: 1)
        XCTAssertEqual(full.origin.y, sampled.origin.y, accuracy: 1)
        XCTAssertEqual(full.size.width, sampled.size.width, accuracy: 1)
        XCTAssertEqual(full.size.height, sampled.size.height, accuracy: 1)
    }
}
