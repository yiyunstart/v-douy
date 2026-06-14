import CoreGraphics
import Foundation
import UIKit
import Vision

/// InspireFace SDK（Pikachu 资源包）· 512 维人脸特征。
/// 仅真机构建链接 InspireFace.framework；模拟器上 isAvailable 恒为 false。
final class InspireFaceEmbeddingEngine {
    static let shared = InspireFaceEmbeddingEngine()

    private let queue = DispatchQueue(label: "com.qitengfei.LocalDouyin.inspireface-embedding")

    var isAvailable: Bool {
        #if INSPIRE_FACE_LINKED
        return queue.sync {
            if let cachedAvailability { return cachedAvailability }
            let available = ensureInitializedLocked()
            cachedAvailability = available
            return available
        }
        #else
        return false
        #endif
    }

    func releaseResourcesIfNeeded() {
        #if INSPIRE_FACE_LINKED
        queue.sync {
            if let session {
                HFReleaseInspireFaceSession(session)
            }
            session = nil
            initialized = false
            initFailed = false
            cachedAvailability = nil
            _ = HFTerminateInspireFace()
        }
        #endif
    }

    func generateEmbedding(
        from cgImage: CGImage,
        faceBoundingBox: NormalizedRect,
        faceObservation: VNFaceObservation? = nil
    ) throws -> Data {
        #if INSPIRE_FACE_LINKED
        return try queue.sync {
            try generateEmbeddingLocked(
                from: cgImage,
                faceBoundingBox: faceBoundingBox
            )
        }
        #else
        throw FaceEmbeddingService.EmbeddingError.requestFailed("InspireFace 仅支持真机")
        #endif
    }

    #if INSPIRE_FACE_LINKED
    private var session: HFSession?
    private var initialized = false
    private var initFailed = false
    private var cachedAvailability: Bool?
    private var featureLength = 512

    private func ensureInitializedLocked() -> Bool {
        if initFailed { return false }
        if initialized, session != nil { return true }

        guard let resourcePath = Self.bundledResourcePath() else {
            initFailed = true
            return false
        }

        if launchStatusIsActive() {
            _ = HFTerminateInspireFace()
        }

        let launchResult = resourcePath.withCString { HFLaunchInspireFace($0) }
        guard launchResult == HSUCCEED, launchStatusIsActive() else {
            _ = HFTerminateInspireFace()
            initFailed = true
            return false
        }

        _ = HFSetAppleCoreMLInferenceMode(HF_APPLE_COREML_INFERENCE_MODE_ANE)

        var length = Int32(0)
        if HFGetFeatureLength(&length) == HSUCCEED, length > 0 {
            featureLength = Int(length)
        } else {
            featureLength = 512
        }

        var handle: HFSession?
        let option = HF_ENABLE_FACE_RECOGNITION
        let result = HFCreateInspireFaceSessionOptional(
            option,
            HF_DETECT_MODE_ALWAYS_DETECT,
            4,
            320,
            -1,
            &handle
        )
        guard result == HSUCCEED, let handle else {
            _ = HFTerminateInspireFace()
            initFailed = true
            return false
        }

        session = handle
        initialized = true
        return true
    }

    private func launchStatusIsActive() -> Bool {
        var launchStatus: Int32 = 0
        guard HFQueryInspireFaceLaunchStatus(&launchStatus) == HSUCCEED else {
            return false
        }
        return launchStatus != 0
    }

    private func generateEmbeddingLocked(
        from cgImage: CGImage,
        faceBoundingBox: NormalizedRect
    ) throws -> Data {
        guard ensureInitializedLocked(), let session else {
            throw FaceEmbeddingService.EmbeddingError.requestFailed("InspireFace 未初始化")
        }

        guard let crop = FaceEmbeddingService.cropForArcFaceInput(
            cgImage: cgImage,
            boundingBox: faceBoundingBox
        ) else {
            throw FaceEmbeddingService.EmbeddingError.cropFailed
        }

        let width = crop.width
        let height = crop.height
        guard width > 0, height > 0 else {
            throw FaceEmbeddingService.EmbeddingError.cropFailed
        }

        var bgrData = Self.makeBGRBuffer(from: crop)
        guard bgrData != nil else {
            throw FaceEmbeddingService.EmbeddingError.cropFailed
        }

        var imageData = HFImageData()
        var stream: HFImageStream?
        let targetBox = CGRect(x: 0, y: 0, width: width, height: height)

        return try bgrData!.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                throw FaceEmbeddingService.EmbeddingError.cropFailed
            }

            imageData.data = base
            imageData.width = Int32(width)
            imageData.height = Int32(height)
            imageData.format = HF_STREAM_BGR
            imageData.rotation = HF_CAMERA_ROTATION_0

            guard HFCreateImageStream(&imageData, &stream) == HSUCCEED, let stream else {
                throw FaceEmbeddingService.EmbeddingError.requestFailed("InspireFace 图像流创建失败")
            }
            defer { HFReleaseImageStream(stream) }

            var results = HFMultipleFaceData()
            guard HFExecuteFaceTrack(session, stream, &results) == HSUCCEED else {
                throw FaceEmbeddingService.EmbeddingError.requestFailed("InspireFace 人脸检测失败")
            }
            let count = Int(results.detectedNum)
            guard count > 0,
                  let rects = results.rects,
                  let tokens = results.tokens else {
                throw FaceEmbeddingService.EmbeddingError.requestFailed("InspireFace 未检测到人脸")
            }

            let index = Self.bestFaceIndex(
                count: count,
                rects: rects,
                target: targetBox
            )
            guard index >= 0, index < count else {
                throw FaceEmbeddingService.EmbeddingError.requestFailed("InspireFace 未匹配到目标人脸")
            }

            var token = tokens[index]
            let outputLength = max(featureLength, 512)
            var floats = [Float](repeating: 0, count: outputLength)
            var extractResult: HResult = HResult(HERR_UNKNOWN)
            floats.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                extractResult = HFFaceFeatureExtractCpy(session, stream, token, base)
            }
            guard extractResult == HSUCCEED else {
                throw FaceEmbeddingService.EmbeddingError.requestFailed("InspireFace 特征提取失败")
            }

            let normalized = PersonCentroidService.normalizeEmbedding(floats.withUnsafeBufferPointer { Data(buffer: $0) })
            guard !normalized.isEmpty else {
                throw FaceEmbeddingService.EmbeddingError.requestFailed("InspireFace 输出为空")
            }
            return normalized
        }
    }

    private static func bundledResourcePath() -> String? {
        FaceModelBundle.inspireFaceResourcePath()
    }

    private static func pixelRect(from box: NormalizedRect, width: Int, height: Int) -> CGRect {
        let w = CGFloat(width)
        let h = CGFloat(height)
        return CGRect(
            x: box.x * w,
            y: (1 - box.y - box.height) * h,
            width: box.width * w,
            height: box.height * h
        )
    }

    private static func bestFaceIndex(count: Int, rects: UnsafePointer<HFaceRect>, target: CGRect) -> Int {
        var bestIndex = -1
        var bestIoU: CGFloat = 0
        for index in 0..<count {
            let rect = rects[index]
            let candidate = CGRect(
                x: CGFloat(rect.x),
                y: CGFloat(rect.y),
                width: CGFloat(rect.width),
                height: CGFloat(rect.height)
            )
            let iou = intersectionOverUnion(candidate, target)
            if iou > bestIoU {
                bestIoU = iou
                bestIndex = index
            }
        }
        return bestIoU > 0.1 ? bestIndex : -1
    }

    private static func intersectionOverUnion(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        guard !intersection.isNull else { return 0 }
        let interArea = intersection.width * intersection.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        guard unionArea > 0 else { return 0 }
        return interArea / unionArea
    }

    private static func makeBGRBuffer(from cgImage: CGImage) -> Data? {
        // Returns owned mutable backing store for HFImageData.
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerRow = width * 4
        var rgba = Data(count: height * bytesPerRow)

        let drawn: Bool = rgba.withUnsafeMutableBytes { rawBuffer in
            guard let context = CGContext(
                data: rawBuffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        var bgr = Data(count: width * height * 3)
        bgr.withUnsafeMutableBytes { rawBGR in
            guard let bgrBase = rawBGR.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            rgba.withUnsafeBytes { rawRGBA in
                guard let rgbaBase = rawRGBA.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                var dst = 0
                for y in 0..<height {
                    for x in 0..<width {
                        let src = (y * width + x) * 4
                        bgrBase[dst] = rgbaBase[src + 2]
                        bgrBase[dst + 1] = rgbaBase[src + 1]
                        bgrBase[dst + 2] = rgbaBase[src]
                        dst += 3
                    }
                }
            }
        }
        return bgr
    }
    #endif
}
