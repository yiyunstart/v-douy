import CoreGraphics
import CoreML
import Foundation
import UIKit
import Vision

/// InsightFace buffalo_sc · w600k_mbf（512 维 ArcFace）Core ML 推理。
final class ArcFaceEmbeddingEngine {
    static let shared = ArcFaceEmbeddingEngine()

    private let queue = DispatchQueue(label: "com.qitengfei.LocalDouyin.arcface-embedding")
    private var model: MLModel?
    private var loadAttempted = false

    var isAvailable: Bool {
        loadModelIfNeeded()
        return model != nil
    }

    func generateEmbedding(
        from cgImage: CGImage,
        faceBoundingBox: NormalizedRect,
        faceObservation: VNFaceObservation? = nil
    ) throws -> Data {
        try queue.sync {
            try generateEmbeddingLocked(
                from: cgImage,
                faceBoundingBox: faceBoundingBox,
                faceObservation: faceObservation
            )
        }
    }

    private func generateEmbeddingLocked(
        from cgImage: CGImage,
        faceBoundingBox: NormalizedRect,
        faceObservation: VNFaceObservation?
    ) throws -> Data {
        guard loadModelIfNeeded(), let model else {
            throw FaceEmbeddingService.EmbeddingError.requestFailed("ArcFace 模型未安装")
        }

        let inputImage: CGImage
        if let observation = faceObservation,
           let landmarks = try FaceAlignmentService.detectLandmarks(in: cgImage, faceObservation: observation),
           let aligned = FaceAlignmentService.alignedFaceImage(from: cgImage, landmarks: landmarks) {
            inputImage = aligned
        } else if let crop = FaceEmbeddingService.cropForArcFaceInput(
            cgImage: cgImage,
            boundingBox: faceBoundingBox
        ) {
            inputImage = resize(crop, to: FaceEmbeddingSchema.arcFaceInputSize) ?? crop
        } else {
            throw FaceEmbeddingService.EmbeddingError.cropFailed
        }

        let features = try runModel(inputImage, model: model)
        let normalized = PersonCentroidService.normalizeEmbedding(features)
        guard !normalized.isEmpty else {
            throw FaceEmbeddingService.EmbeddingError.requestFailed("ArcFace 输出为空")
        }
        return normalized
    }

    @discardableResult
    private func loadModelIfNeeded() -> Bool {
        if loadAttempted { return model != nil }
        loadAttempted = true

        guard let url = FaceModelBundle.arcFaceModelURL() else {
            return false
        }

        do {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .all
            model = try MLModel(contentsOf: url, configuration: configuration)
            return true
        } catch {
            model = nil
            return false
        }
    }

    private func runModel(_ cgImage: CGImage, model: MLModel) throws -> Data {
        let size = FaceEmbeddingSchema.arcFaceInputSize
        guard let array = try? MLMultiArray(
            shape: [1, 3, NSNumber(value: size), NSNumber(value: size)],
            dataType: .float32
        ) else {
            throw FaceEmbeddingService.EmbeddingError.requestFailed("无法分配输入张量")
        }

        try fillNCHW(array: array, from: cgImage)

        let provider = try MLDictionaryFeatureProvider(dictionary: ["input": array])
        let output = try model.prediction(from: provider)

        let key = output.featureNames.first { $0.hasPrefix("var_") } ?? "var_854"
        guard let embeddingArray = output.featureValue(for: key)?.multiArrayValue else {
            throw FaceEmbeddingService.EmbeddingError.requestFailed("ArcFace 无 embedding 输出")
        }

        return multiArrayToData(embeddingArray)
    }

    private func fillNCHW(array: MLMultiArray, from cgImage: CGImage) throws {
        let size = FaceEmbeddingSchema.arcFaceInputSize
        guard let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: size * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw FaceEmbeddingService.EmbeddingError.cropFailed
        }

        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let data = context.data else {
            throw FaceEmbeddingService.EmbeddingError.cropFailed
        }

        let bytes = data.bindMemory(to: UInt8.self, capacity: size * size * 4)
        let mean = FaceEmbeddingSchema.arcFaceMean
        let scale = FaceEmbeddingSchema.arcFaceScale
        let plane = size * size

        for y in 0..<size {
            for x in 0..<size {
                let offset = (y * size + x) * 4
                let r = (Float(bytes[offset]) - mean) / scale
                let g = (Float(bytes[offset + 1]) - mean) / scale
                let b = (Float(bytes[offset + 2]) - mean) / scale
                let index = y * size + x
                array[index] = NSNumber(value: r)
                array[plane + index] = NSNumber(value: g)
                array[plane * 2 + index] = NSNumber(value: b)
            }
        }
    }

    private func multiArrayToData(_ array: MLMultiArray) -> Data {
        let count = array.count
        var floats = [Float](repeating: 0, count: count)
        for index in 0..<count {
            floats[index] = array[index].floatValue
        }
        return Data(bytes: &floats, count: floats.count * MemoryLayout<Float>.size)
    }

    private func resize(_ image: CGImage, to side: Int) -> CGImage? {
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
}
