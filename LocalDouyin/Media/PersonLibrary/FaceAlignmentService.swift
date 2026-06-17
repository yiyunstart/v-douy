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

        var missingCount: Int { 0 }
    }

    /// SCRFD / InsightFace 5 点（图像坐标：左→右）→ ArcFace 对齐用 LandmarkPoints。
    static func landmarks(fromPixelKeypoints points: [CGPoint]) -> LandmarkPoints? {
        guard points.count >= 5 else { return nil }
        return LandmarkPoints(
            leftEye: points[0],
            rightEye: points[1],
            nose: points[2],
            leftMouth: points[3],
            rightMouth: points[4]
        )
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
              let subjectLeftEye = centroid(
                of: landmarks.leftEye,
                in: observation,
                imageWidth: imageWidth,
                imageHeight: imageHeight
              ),
              let subjectRightEye = centroid(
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

        // Vision 的 left/right 是「被摄者视角」；InsightFace 模板是「图像坐标左→右」，须对调双眼。
        return LandmarkPoints(
            leftEye: subjectRightEye,
            rightEye: subjectLeftEye,
            nose: nose,
            leftMouth: sortedMouth.first ?? nose,
            rightMouth: sortedMouth.last ?? nose
        )
    }

    /// 先裁人脸 ROI，再 Umeyama 对齐；失败则与展示头像同区域的 112×112 缩放。
    static func resolveAlignedChip(
        from cgImage: CGImage,
        boundingBox: NormalizedRect,
        landmarks: LandmarkPoints?
    ) -> CGImage? {
        let cropRect = faceCropRect(in: cgImage, boundingBox: boundingBox, landmarks: landmarks)
        guard let cropped = cgImage.cropping(to: cropRect.integral) else {
            return portraitFallbackChip(from: cgImage, boundingBox: boundingBox)
        }

        let localLandmarks = landmarks.map { translateLandmarks($0, origin: cropRect.origin) }
        if let localLandmarks,
           let aligned = alignedFaceImage(from: cropped, landmarks: localLandmarks) {
            return aligned
        }

        return portraitFallbackChip(from: cgImage, boundingBox: boundingBox)
    }

    static func alignedFaceImage(
        from cgImage: CGImage,
        landmarks: LandmarkPoints,
        outputSize: Int = FaceEmbeddingSchema.arcFaceInputSize
    ) -> CGImage? {
        guard let forward = similarityTransform(
            from: landmarks.asArray,
            to: templatePoints
        ) else {
            return nil
        }

        let inverse = forward.inverted()
        guard inverse.a.isFinite, inverse.d.isFinite else { return nil }

        let side = CGFloat(outputSize)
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
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))

        // 模板坐标：原点左上、y 向下（与 OpenCV warpAffine 一致）。
        context.translateBy(x: 0, y: side)
        context.scaleBy(x: 1, y: -1)
        // warpAffine 使用 dst→src 的逆变换采样。
        context.concatenate(inverse)
        context.draw(
            cgImage,
            in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        )
        guard let drawn = context.makeImage() else { return nil }
        return hasFaceLikeContent(drawn) ? drawn : nil
    }

    // MARK: - Geometry

    private static func portraitFallbackChip(
        from cgImage: CGImage,
        boundingBox: NormalizedRect
    ) -> CGImage? {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let facePixels = PersonPortraitCropService.visionRectToPixels(
            boundingBox,
            imageWidth: width,
            imageHeight: height
        )
        let square = PersonPortraitCropService.squareCropRect(
            around: facePixels,
            expansionFactor: PersonPortraitPolicy.squareExpansionFactor,
            imageSize: CGSize(width: width, height: height)
        )
        guard let cropped = cgImage.cropping(to: square.integral) else { return nil }
        return resizeSquare(cropped, side: FaceEmbeddingSchema.arcFaceInputSize)
    }

    private static func faceCropRect(
        in cgImage: CGImage,
        boundingBox: NormalizedRect,
        landmarks: LandmarkPoints?
    ) -> CGRect {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let imageSize = CGSize(width: width, height: height)

        let faceRect: CGRect
        if let landmarks {
            let xs = landmarks.asArray.map(\.x)
            let ys = landmarks.asArray.map(\.y)
            faceRect = CGRect(
                x: xs.min() ?? 0,
                y: ys.min() ?? 0,
                width: max(1, (xs.max() ?? 1) - (xs.min() ?? 0)),
                height: max(1, (ys.max() ?? 1) - (ys.min() ?? 0))
            )
        } else {
            faceRect = PersonPortraitCropService.visionRectToPixels(
                boundingBox,
                imageWidth: width,
                imageHeight: height
            )
        }

        return PersonPortraitCropService.squareCropRect(
            around: faceRect,
            expansionFactor: FaceEmbeddingSchema.arcFaceCropExpansion,
            imageSize: imageSize
        )
    }

    private static func translateLandmarks(_ landmarks: LandmarkPoints, origin: CGPoint) -> LandmarkPoints {
        func shift(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        }
        return LandmarkPoints(
            leftEye: shift(landmarks.leftEye),
            rightEye: shift(landmarks.rightEye),
            nose: shift(landmarks.nose),
            leftMouth: shift(landmarks.leftMouth),
            rightMouth: shift(landmarks.rightMouth)
        )
    }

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

    private static func similarityTransform(from source: [CGPoint], to destination: [CGPoint]) -> CGAffineTransform? {
        guard source.count == destination.count, source.count >= 2 else { return nil }

        let srcCenter = average(source)
        let dstCenter = average(destination)

        var a: CGFloat = 0
        var b: CGFloat = 0
        var srcVar: CGFloat = 0

        for index in 0..<source.count {
            let sx = source[index].x - srcCenter.x
            let sy = source[index].y - srcCenter.y
            let dx = destination[index].x - dstCenter.x
            let dy = destination[index].y - dstCenter.y
            a += sx * dx + sy * dy
            b += sx * dy - sy * dx
            srcVar += sx * sx + sy * sy
        }

        guard srcVar > 1e-6 else { return nil }

        let aPrime = a / srcVar
        let bPrime = b / srcVar
        let tx = dstCenter.x - (aPrime * srcCenter.x - bPrime * srcCenter.y)
        let ty = dstCenter.y - (bPrime * srcCenter.x + aPrime * srcCenter.y)
        return CGAffineTransform(a: aPrime, b: bPrime, c: -bPrime, d: aPrime, tx: tx, ty: ty)
    }

    private static func average(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let sum = points.reduce(CGPoint.zero) { partial, point in
            CGPoint(x: partial.x + point.x, y: partial.y + point.y)
        }
        let count = CGFloat(points.count)
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }

    private static func resizeSquare(_ image: CGImage, side: Int) -> CGImage? {
        guard side > 0 else { return nil }
        if image.width == side, image.height == side { return image }
        guard let context = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }

    private static func hasFaceLikeContent(_ image: CGImage) -> Bool {
        luminanceVariance(of: image, sampleSide: 16) > 80
    }

    private static func luminanceVariance(of image: CGImage, sampleSide: Int) -> Float {
        guard let context = CGContext(
            data: nil,
            width: sampleSide,
            height: sampleSide,
            bitsPerComponent: 8,
            bytesPerRow: sampleSide * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return 0
        }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: sampleSide, height: sampleSide))
        guard let data = context.data else { return 0 }
        let bytes = data.bindMemory(to: UInt8.self, capacity: sampleSide * sampleSide * 4)

        var sum: Float = 0
        var sumSq: Float = 0
        let count = sampleSide * sampleSide
        for index in 0..<count {
            let offset = index * 4
            let luminance = 0.299 * Float(bytes[offset])
                + 0.587 * Float(bytes[offset + 1])
                + 0.114 * Float(bytes[offset + 2])
            sum += luminance
            sumSq += luminance * luminance
        }
        let mean = sum / Float(count)
        return max(0, sumSq / Float(count) - mean * mean)
    }
}
