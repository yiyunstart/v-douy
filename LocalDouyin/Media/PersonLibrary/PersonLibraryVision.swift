import AVFoundation
import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import UIKit
import Vision

// MARK: - Vision Runtime

/// Vision 请求全局串行 + 模拟器 CPU 回退，避免并发创建 inference context 失败。
enum PersonLibraryVisionRuntime {
    private static let performQueue = DispatchQueue(label: "com.qitengfei.LocalDouyin.person-library.vision")

    static var prefersCPUOnly: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    static func perform(_ request: VNRequest, on handler: VNImageRequestHandler) throws {
        try perform([request], on: handler)
    }

    static func perform(_ requests: [VNRequest], on handler: VNImageRequestHandler) throws {
        try performQueue.sync {
            if prefersCPUOnly {
                requests.forEach { $0.usesCPUOnly = true }
            }
            try handler.perform(requests)
        }
    }
}

// MARK: - Detection Result

struct FaceDetectionResult {
    let boundingBox: NormalizedRect
    let captureQuality: Float
    /// Vision 矩形检测附带 observation；SCRFD 路径为 nil。
    let observation: VNFaceObservation?
    /// SCRFD 5 点关键点（像素坐标）；Vision 路径为 nil。
    let scrfdLandmarks: FaceAlignmentService.LandmarkPoints?

    init(
        boundingBox: NormalizedRect,
        captureQuality: Float,
        observation: VNFaceObservation? = nil,
        scrfdLandmarks: FaceAlignmentService.LandmarkPoints? = nil
    ) {
        self.boundingBox = boundingBox
        self.captureQuality = captureQuality
        self.observation = observation
        self.scrfdLandmarks = scrfdLandmarks
    }
}

// MARK: - Face Detection

enum FaceDetectionService {
    static func detectFaces(in cgImage: CGImage) throws -> [FaceDetectionResult] {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try PersonLibraryVisionRuntime.perform(request, on: handler)

        guard let observations = request.results, !observations.isEmpty else {
            return []
        }

        return observations.map { observation in
            let box = observation.boundingBox
            let quality: Float
            if let captureQuality = observation.faceCaptureQuality {
                quality = captureQuality
            } else {
                // Vision 常不返回 captureQuality（模拟器/部分真机），避免被质量门控整批丢弃。
                let area = Float(box.width * box.height)
                quality = min(1, max(0.5, area * 4))
            }
            return FaceDetectionResult(
                boundingBox: NormalizedRect(
                    x: box.origin.x,
                    y: box.origin.y,
                    width: box.size.width,
                    height: box.size.height
                ),
                captureQuality: quality,
                observation: observation,
                scrfdLandmarks: nil
            )
        }
    }
}

// MARK: - Embedding

enum FaceEmbeddingService {
    enum EmbeddingError: LocalizedError {
        case cropFailed
        case requestFailed(String)

        var errorDescription: String? {
            switch self {
            case .cropFailed: return "人脸裁剪失败。"
            case .requestFailed(let message): return "特征提取失败：\(message)"
            }
        }
    }

    static var isArcFaceModelAvailable: Bool {
        ArcFaceEmbeddingEngine.shared.isAvailable
    }

    static var isInspireFaceModelAvailable: Bool {
        InspireFaceEmbeddingEngine.shared.isAvailable
    }

    static func resolvedBackend() -> FaceEmbeddingBackend {
        resolvedPersonLibraryBackend() ?? normalizedPreferredBackend()
    }

    /// 实际可用于人员库 ingest 的后端；无 ArcFace/InspireFace 时为 nil。
    static func resolvedPersonLibraryBackend() -> FaceEmbeddingBackend? {
        switch normalizedPreferredBackend() {
        case .inspireFace:
            if InspireFaceEmbeddingEngine.shared.isAvailable { return .inspireFace }
            if ArcFaceEmbeddingEngine.shared.isAvailable { return .arcFace }
            return nil
        case .arcFace:
            if ArcFaceEmbeddingEngine.shared.isAvailable { return .arcFace }
            if InspireFaceEmbeddingEngine.shared.isAvailable { return .inspireFace }
            return nil
        case .featurePrint:
            return nil
        }
    }

    static var isPersonLibraryEmbeddingAvailable: Bool {
        resolvedPersonLibraryBackend() != nil
    }

    static var currentSchemaVersion: Int {
        schemaVersion(for: resolvedBackend())
    }

    static func schemaVersion(for backend: FaceEmbeddingBackend) -> Int {
        switch backend {
        case .arcFace:
            return ArcFaceEmbeddingEngine.shared.embeddingSchemaVersion
        case .inspireFace:
            return FaceEmbeddingBackend.inspireFace.schemaVersion
        case .featurePrint:
            return FaceEmbeddingBackend.featurePrint.schemaVersion
        }
    }

    static var resolvedArcFaceDisplayName: String {
        ArcFaceEmbeddingEngine.shared.displayName
    }

    private static func normalizedPreferredBackend() -> FaceEmbeddingBackend {
        let preferred = PersonLibraryPreferences.embeddingBackend
        return preferred.supportsPersonLibrary ? preferred : .arcFace
    }

    static func generateEmbedding(fromAligned aligned: CGImage) throws -> Data {
        guard let backend = resolvedPersonLibraryBackend() else {
            throw EmbeddingError.requestFailed("人员库需要 ArcFace 或 InspireFace 人脸 Re-ID 模型。")
        }
        switch backend {
        case .arcFace:
            return try ArcFaceEmbeddingEngine.shared.generateEmbedding(fromAligned: aligned)
        case .inspireFace:
            return try InspireFaceEmbeddingEngine.shared.generateEmbedding(fromAligned: aligned)
        case .featurePrint:
            throw EmbeddingError.requestFailed("FeaturePrint 不属于人员库。")
        }
    }

    static func generateEmbedding(
        from cgImage: CGImage,
        faceBoundingBox: NormalizedRect,
        faceObservation: VNFaceObservation? = nil
    ) throws -> Data {
        guard let backend = resolvedPersonLibraryBackend() else {
            throw EmbeddingError.requestFailed(
                "人员库需要 ArcFace 或 InspireFace 人脸 Re-ID 模型，不能使用 Vision FeaturePrint 图片特征。"
            )
        }

        switch backend {
        case .inspireFace:
            return try InspireFaceEmbeddingEngine.shared.generateEmbedding(
                from: cgImage,
                faceBoundingBox: faceBoundingBox,
                faceObservation: faceObservation
            )
        case .arcFace:
            return try ArcFaceEmbeddingEngine.shared.generateEmbedding(
                from: cgImage,
                faceBoundingBox: faceBoundingBox,
                faceObservation: faceObservation
            )
        case .featurePrint:
            throw EmbeddingError.requestFailed("FeaturePrint 不属于人员库。")
        }
    }

    /// ArcFace / 无 landmark 时的方形人脸裁剪（112 对齐前）。
    static func cropForArcFaceInput(cgImage: CGImage, boundingBox: NormalizedRect) -> CGImage? {
        cropSquare(
            cgImage: cgImage,
            boundingBox: boundingBox,
            expansion: FaceEmbeddingSchema.arcFaceCropExpansion
        )
    }

    /// InspireFace：从原图按检测框重裁，缩放到 track 工作尺寸（勿用 112 对齐 chip）。
    static func cropForInspireFaceTrack(cgImage: CGImage, boundingBox: NormalizedRect) -> CGImage? {
        guard let cropped = cropSquare(
            cgImage: cgImage,
            boundingBox: boundingBox,
            expansion: FaceEmbeddingSchema.inspireFaceCropExpansion
        ) else {
            return nil
        }
        return resizeSquareImage(cropped, side: FaceEmbeddingSchema.inspireFaceTrackInputSide)
    }

    private static func resizeSquareImage(_ image: CGImage, side: Int) -> CGImage? {
        guard side > 0 else { return nil }
        guard image.width == side, image.height == side else {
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
        return image
    }

    private static func cropForEmbedding(cgImage: CGImage, boundingBox: NormalizedRect) -> CGImage? {
        cropSquare(cgImage: cgImage, boundingBox: boundingBox, expansion: 1.15)
    }

    private static func cropSquare(
        cgImage: CGImage,
        boundingBox: NormalizedRect,
        expansion: CGFloat
    ) -> CGImage? {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)

        var rect = CGRect(
            x: boundingBox.x * width,
            y: (1 - boundingBox.y - boundingBox.height) * height,
            width: boundingBox.width * width,
            height: boundingBox.height * height
        )

        let center = CGPoint(x: rect.midX, y: rect.midY)
        let expandedSide = max(rect.width, rect.height) * expansion
        rect = CGRect(
            x: center.x - expandedSide / 2,
            y: center.y - expandedSide / 2,
            width: expandedSide,
            height: expandedSide
        )

        rect = rect.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard rect.width > 1, rect.height > 1 else { return nil }
        return cgImage.cropping(to: rect.integral)
    }
}

// MARK: - Portrait Crop

enum PersonPortraitCropService {
    struct CropResult {
        let jpegData: Data
        let pixelSize: Int
        let cropRectPixels: CGRect
    }

    static func cropAndEncodePortrait(
        from cgImage: CGImage,
        faceBoundingBox: NormalizedRect
    ) -> CropResult? {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)

        let facePixels = visionRectToPixels(faceBoundingBox, imageWidth: width, imageHeight: height)
        let square = squareCropRect(
            around: facePixels,
            expansionFactor: PersonPortraitPolicy.squareExpansionFactor,
            imageSize: CGSize(width: width, height: height)
        )

        guard let cropped = cgImage.cropping(to: square.integral) else { return nil }

        let scaled = scaleIfNeeded(cropped, maxEdge: PersonPortraitPolicy.maxPortraitEdgePixels)
        guard let jpeg = UIImage(cgImage: scaled).jpegData(compressionQuality: PersonPortraitPolicy.jpegQuality) else {
            return nil
        }

        return CropResult(
            jpegData: jpeg,
            pixelSize: max(scaled.width, scaled.height),
            cropRectPixels: square
        )
    }

    /// 无脸时取画面中心正方形作为头像。
    static func cropAndEncodeCenterSquare(from cgImage: CGImage) -> CropResult? {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let side = min(width, height)
        let square = CGRect(
            x: (width - side) / 2,
            y: (height - side) / 2,
            width: side,
            height: side
        ).integral

        guard let cropped = cgImage.cropping(to: square) else { return nil }

        let scaled = scaleIfNeeded(cropped, maxEdge: PersonPortraitPolicy.maxPortraitEdgePixels)
        guard let jpeg = UIImage(cgImage: scaled).jpegData(compressionQuality: PersonPortraitPolicy.jpegQuality) else {
            return nil
        }

        return CropResult(
            jpegData: jpeg,
            pixelSize: max(scaled.width, scaled.height),
            cropRectPixels: square
        )
    }

    static func normalizedCenterSquareBounds(imageSize: CGSize) -> NormalizedRect {
        let width = imageSize.width
        let height = imageSize.height
        let side = min(width, height)
        let pixelSquare = CGRect(
            x: (width - side) / 2,
            y: (height - side) / 2,
            width: side,
            height: side
        )
        return NormalizedRect(
            x: pixelSquare.minX / width,
            y: 1 - (pixelSquare.minY + pixelSquare.height) / height,
            width: pixelSquare.width / width,
            height: pixelSquare.height / height
        )
    }

    static func visionRectToPixels(
        _ rect: NormalizedRect,
        imageWidth: CGFloat,
        imageHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: rect.x * imageWidth,
            y: (1 - rect.y - rect.height) * imageHeight,
            width: rect.width * imageWidth,
            height: rect.height * imageHeight
        )
    }

    static func squareCropRect(
        around faceRect: CGRect,
        expansionFactor: CGFloat,
        imageSize: CGSize
    ) -> CGRect {
        let center = CGPoint(x: faceRect.midX, y: faceRect.midY)
        var side = expansionFactor * max(faceRect.width, faceRect.height)

        var square = CGRect(
            x: center.x - side / 2,
            y: center.y - side / 2,
            width: side,
            height: side
        )

        let bounds = CGRect(origin: .zero, size: imageSize)
        square = clampSquare(square, within: bounds)

        if square.width < side {
            side = min(imageSize.width, imageSize.height)
            square = CGRect(
                x: center.x - side / 2,
                y: center.y - side / 2,
                width: side,
                height: side
            )
            square = clampSquare(square, within: bounds)
        }

        return square
    }

    private static func clampSquare(_ square: CGRect, within bounds: CGRect) -> CGRect {
        var result = square
        if result.minX < bounds.minX {
            result.origin.x = bounds.minX
        }
        if result.minY < bounds.minY {
            result.origin.y = bounds.minY
        }
        if result.maxX > bounds.maxX {
            result.origin.x = bounds.maxX - result.width
        }
        if result.maxY > bounds.maxY {
            result.origin.y = bounds.maxY - result.height
        }
        result = result.intersection(bounds)
        let side = min(result.width, result.height)
        return CGRect(x: result.minX, y: result.minY, width: side, height: side)
    }

    private static func scaleIfNeeded(_ image: CGImage, maxEdge: Int) -> CGImage {
        let longEdge = max(image.width, image.height)
        guard longEdge > maxEdge else { return image }

        let scale = CGFloat(maxEdge) / CGFloat(longEdge)
        let newWidth = Int(CGFloat(image.width) * scale)
        let newHeight = Int(CGFloat(image.height) * scale)

        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: image.bitsPerComponent,
            bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: image.bitmapInfo.rawValue
        ) else {
            return image
        }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return context.makeImage() ?? image
    }
}

// MARK: - Frame Clarity

enum FrameClarityScorer {
    private static let analysisMaxEdge = 320

    /// 拉普拉斯方差，越高越清晰；归一化到 0…1。
    static func score(_ cgImage: CGImage) -> Float {
        guard let scaled = downscale(cgImage, maxEdge: analysisMaxEdge),
              let gray = grayscaleBytes(from: scaled) else {
            return 0
        }

        let width = scaled.width
        let height = scaled.height
        guard width > 2, height > 2 else { return 0 }

        var laplacianSum: Double = 0
        var laplacianSumSq: Double = 0
        var count = 0

        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let index = y * width + x
                let center = Int(gray[index])
                let top = Int(gray[index - width])
                let bottom = Int(gray[index + width])
                let left = Int(gray[index - 1])
                let right = Int(gray[index + 1])
                let laplacian = 4 * center - top - bottom - left - right
                laplacianSum += Double(laplacian)
                laplacianSumSq += Double(laplacian * laplacian)
                count += 1
            }
        }

        guard count > 0 else { return 0 }
        let mean = laplacianSum / Double(count)
        let variance = max(0, laplacianSumSq / Double(count) - mean * mean)
        return Float(min(1, variance / 800))
    }

    private static func downscale(_ image: CGImage, maxEdge: Int) -> CGImage? {
        let longEdge = max(image.width, image.height)
        guard longEdge > maxEdge else { return image }

        let scale = CGFloat(maxEdge) / CGFloat(longEdge)
        let newWidth = Int(CGFloat(image.width) * scale)
        let newHeight = Int(CGFloat(image.height) * scale)

        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return context.makeImage()
    }

    private static func grayscaleBytes(from image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        let bytesPerRow = width
        var bytes = [UInt8](repeating: 0, count: width * height)

        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }
}

// MARK: - Video Frame Extraction

enum VideoFaceFrameExtractor {
    enum ExtractorError: LocalizedError {
        case assetUnavailable
        case frameFailed

        var errorDescription: String? {
            switch self {
            case .assetUnavailable: return "无法加载视频资源。"
            case .frameFailed: return "抽帧失败。"
            }
        }
    }

    static var backgroundSampleCount: Int {
        if PersonLibraryPreferences.portraitCachingEnabled {
            return VideoIndexingPolicy.portraitOnlyMaxSampleFramesPerVideo
        }
        return VideoIndexingPolicy.maxSampleFramesPerVideo
    }

    static func uniformTimestamps(duration: TimeInterval, count: Int) -> [TimeInterval] {
        guard duration > 0, count > 0 else { return [0] }
        if count == 1 { return [duration / 2] }

        let step = duration / Double(count + 1)
        return (1...count).map { Double($0) * step }
    }

    static func extractFrames(
        from asset: AVAsset,
        at timestamps: [TimeInterval]
    ) async throws -> [(time: TimeInterval, image: CGImage)] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.maximumSize = CGSize(
            width: PersonPortraitPolicy.maxPortraitEdgePixels,
            height: PersonPortraitPolicy.maxPortraitEdgePixels
        )

        var results: [(TimeInterval, CGImage)] = []

        for time in timestamps {
            let cmTime = CMTime(seconds: time, preferredTimescale: 600)
            do {
                let (cgImage, _) = try await generator.image(at: cmTime)
                results.append((time, cgImage))
            } catch {
                continue
            }
        }

        guard !results.isEmpty else {
            throw ExtractorError.frameFailed
        }

        return results
    }

    static func extractSingleFrame(
        from asset: AVAsset,
        at time: TimeInterval
    ) async throws -> CGImage {
        let frames = try await extractFrames(from: asset, at: [time])
        guard let first = frames.first?.image else {
            throw ExtractorError.frameFailed
        }
        return first
    }
}

// MARK: - Playback Frame Capture

/// 从正在播放的 AVPlayer 取帧；相册视频用 AVAssetImageGenerator 常会报 Cannot Open。
final class PlaybackVideoFrameCapture {
    private var videoOutput: AVPlayerItemVideoOutput?
    private weak var playerItem: AVPlayerItem?
    private static let ciContext = CIContext(options: nil)

    func attach(to player: AVPlayer) {
        detach()
        installOutput(on: player.currentItem)
    }

    func detach() {
        if let playerItem, let videoOutput {
            playerItem.remove(videoOutput)
        }
        playerItem = nil
        videoOutput = nil
    }

    func copyFrame(at time: CMTime) -> CGImage? {
        guard let videoOutput,
              let pixelBuffer = videoOutput.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
        else { return nil }
        return Self.makeCGImage(from: pixelBuffer)
    }

    private func installOutput(on item: AVPlayerItem?) {
        guard let item else { return }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        item.add(output)
        videoOutput = output
        playerItem = item
    }

    private static func makeCGImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        return ciContext.createCGImage(ciImage, from: ciImage.extent)
    }
}

enum PlaybackFrameExtractor {
    private static let photoRepository = PhotoLibraryRepository()

    static func extractFrame(
        player: AVPlayer,
        mediaItem: MediaItem,
        at time: TimeInterval,
        frameCapture: PlaybackVideoFrameCapture
    ) async throws -> CGImage {
        guard let item = player.currentItem else {
            throw VideoFaceFrameExtractor.ExtractorError.assetUnavailable
        }
        guard item.status == .readyToPlay else {
            throw VideoFaceFrameExtractor.ExtractorError.assetUnavailable
        }

        let cmTime = CMTime(seconds: time, preferredTimescale: 600)
        if let image = frameCapture.copyFrame(at: cmTime) {
            return image
        }

        if let image = try? await VideoFaceFrameExtractor.extractSingleFrame(from: item.asset, at: time) {
            return image
        }

        if mediaItem.source == .photoLibrary {
            let freshAsset = try await photoRepository.resolveAVAsset(for: mediaItem)
            return try await VideoFaceFrameExtractor.extractSingleFrame(from: freshAsset, at: time)
        }

        throw VideoFaceFrameExtractor.ExtractorError.frameFailed
    }
}

// MARK: - Quality

enum FaceQualityScorer {
    static let minimumCaptureQuality: Float = 0.35
    static let minimumFaceWidthFraction: CGFloat = 0.06

    static func score(
        detection: FaceDetectionResult,
        imageSize: CGSize
    ) -> Float {
        let base = detection.captureQuality
        let facePixels = PersonPortraitCropService.visionRectToPixels(
            detection.boundingBox,
            imageWidth: imageSize.width,
            imageHeight: imageSize.height
        )
        let widthFraction = facePixels.width / max(imageSize.width, 1)
        let sizeBonus: Float = widthFraction >= minimumFaceWidthFraction ? 0.1 : -0.2
        return max(0, min(1, base + sizeBonus))
    }

    static func passesThreshold(
        detection: FaceDetectionResult,
        imageSize: CGSize
    ) -> Bool {
        detection.captureQuality >= minimumCaptureQuality
            && PersonPortraitCropService.visionRectToPixels(
                detection.boundingBox,
                imageWidth: imageSize.width,
                imageHeight: imageSize.height
            ).width / max(imageSize.width, 1) >= minimumFaceWidthFraction
    }
}
