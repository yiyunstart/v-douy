import CoreGraphics
import Vision

/// InsightFace 5 点模板（112×112），用于 ArcFace 对齐。
enum FaceAlignmentService {
    private static let templatePoints: [CGPoint] = [
        CGPoint(x: 38.2946, y: 51.6963),
        CGPoint(x: 73.5318, y: 51.5014),
        CGPoint(x: 56.0252, y: 71.7366),
        CGPoint(x: 41.5493, y: 92.3655),
        CGPoint(x: 70.7299, y: 92.2041),
    ]

    struct LandmarkPoints {
        let leftEye: CGPoint
        let rightEye: CGPoint
        let nose: CGPoint
        let leftMouth: CGPoint
        let rightMouth: CGPoint

        var asArray: [CGPoint] {
            [leftEye, rightEye, nose, leftMouth, rightMouth]
        }
    }

    static func detectLandmarks(
        in cgImage: CGImage,
        faceObservation: VNFaceObservation
    ) throws -> LandmarkPoints? {
        let imageWidth = CGFloat(cgImage.width)
        let imageHeight = CGFloat(cgImage.height)
        let request = VNDetectFaceLandmarksRequest()
        request.inputFaceObservations = [faceObservation]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try PersonLibraryVisionRuntime.perform(request, on: handler)

        guard let observation = request.results?.first,
              let landmarks = observation.landmarks,
              let leftEye = centroid(
                of: landmarks.leftEye,
                in: observation,
                imageWidth: imageWidth,
                imageHeight: imageHeight
              ),
              let rightEye = centroid(
                of: landmarks.rightEye,
                in: observation,
                imageWidth: imageWidth,
                imageHeight: imageHeight
              ),
              let nose = centroid(
                of: landmarks.nose,
                in: observation,
                imageWidth: imageWidth,
                imageHeight: imageHeight
              ),
              let mouth = landmarks.outerLips ?? landmarks.innerLips else {
            return nil
        }

        let mouthPoints = mouth.normalizedPoints
        guard mouthPoints.count >= 2 else { return nil }

        let sortedMouth = mouthPoints
            .map { pixelPoint($0, observation: observation, imageWidth: imageWidth, imageHeight: imageHeight) }
            .sorted { $0.x < $1.x }

        return LandmarkPoints(
            leftEye: leftEye,
            rightEye: rightEye,
            nose: nose,
            leftMouth: sortedMouth.first ?? nose,
            rightMouth: sortedMouth.last ?? nose
        )
    }

    static func alignedFaceImage(
        from cgImage: CGImage,
        landmarks: LandmarkPoints,
        outputSize: Int = FaceEmbeddingSchema.arcFaceInputSize
    ) -> CGImage? {
        let transform = similarityTransform(
            from: landmarks.asArray,
            to: templatePoints
        ) ?? .identity

        let side = CGFloat(outputSize)
        var aligned = CGRect(x: 0, y: 0, width: side, height: side)
        guard let context = CGContext(
            data: nil,
            width: outputSize,
            height: outputSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .high
        context.concatenate(transform)
        context.draw(cgImage, in: imagePixelRect(for: cgImage))
        guard let drawn = context.makeImage() else { return nil }

        return drawn.cropping(to: aligned.integral) ?? drawn
    }

    // MARK: - Geometry

    private static func centroid(
        of region: VNFaceLandmarkRegion2D?,
        in observation: VNFaceObservation,
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> CGPoint? {
        guard let region, !region.normalizedPoints.isEmpty else { return nil }
        let points = region.normalizedPoints.map {
            pixelPoint($0, observation: observation, imageWidth: imageWidth, imageHeight: imageHeight)
        }
        let sum = points.reduce(CGPoint.zero) { partial, point in
            CGPoint(x: partial.x + point.x, y: partial.y + point.y)
        }
        let count = CGFloat(points.count)
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }

    private static func pixelPoint(
        _ point: CGPoint,
        observation: VNFaceObservation,
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> CGPoint {
        let box = observation.boundingBox
        let x = (box.origin.x + point.x * box.width) * imageWidth
        let y = (1 - box.origin.y - box.height + point.y * box.height) * imageHeight
        return CGPoint(x: x, y: y)
    }

    private static func imagePixelRect(for cgImage: CGImage) -> CGRect {
        CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
    }

    private static func similarityTransform(from source: [CGPoint], to destination: [CGPoint]) -> CGAffineTransform? {
        guard source.count == destination.count, source.count >= 2 else { return nil }

        let srcCenter = average(source)
        let dstCenter = average(destination)

        var numerator: CGFloat = 0
        var denominator: CGFloat = 0

        for index in 0..<source.count {
            let s = CGPoint(x: source[index].x - srcCenter.x, y: source[index].y - srcCenter.y)
            let d = CGPoint(x: destination[index].x - dstCenter.x, y: destination[index].y - dstCenter.y)
            numerator += s.x * d.x + s.y * d.y
            denominator += s.x * s.x + s.y * s.y
        }

        guard denominator > 0 else { return nil }
        let scale = numerator / denominator

        let tx = dstCenter.x - scale * srcCenter.x
        let ty = dstCenter.y - scale * srcCenter.y
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty)
    }

    private static func average(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let sum = points.reduce(CGPoint.zero) { partial, point in
            CGPoint(x: partial.x + point.x, y: partial.y + point.y)
        }
        let count = CGFloat(points.count)
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }
}
