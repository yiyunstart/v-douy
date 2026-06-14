import AVFoundation
import CoreGraphics
import UIKit

enum VisionLabCoordinateMapper {
    static func viewRect(
        for normalized: NormalizedRect,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata
    ) -> CGRect {
        BodyPoseCoordinateMapper.viewRect(
            for: normalized,
            videoSize: videoSize,
            viewSize: viewSize,
            metadata: metadata
        )
    }

    static func viewPoint(
        normalized: CGPoint,
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata
    ) -> CGPoint {
        viewPoint(
            normalized: normalized,
            videoSize: videoSize,
            viewSize: viewSize,
            videoGravity: metadata.videoGravity
        )
    }

    static func viewPoints(
        normalizedPoints: [CGPoint],
        videoSize: CGSize,
        viewSize: CGSize,
        metadata: VideoDisplayMetadata
    ) -> [CGPoint] {
        normalizedPoints.map {
            viewPoint(
                normalized: $0,
                videoSize: videoSize,
                viewSize: viewSize,
                metadata: metadata
            )
        }
    }

    private static func viewPoint(
        normalized: CGPoint,
        videoSize: CGSize,
        viewSize: CGSize,
        videoGravity: AVLayerVideoGravity
    ) -> CGPoint {
        guard videoSize.width > 0, videoSize.height > 0,
              viewSize.width > 0, viewSize.height > 0 else {
            return .zero
        }

        let displayRect = BodyPoseCoordinateMapper.videoDisplayRect(
            viewSize: viewSize,
            videoSize: videoSize,
            videoGravity: videoGravity
        )

        return CGPoint(
            x: displayRect.minX + normalized.x * displayRect.width,
            y: displayRect.minY + (1 - normalized.y) * displayRect.height
        )
    }
}
