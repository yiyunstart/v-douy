import CoreGraphics
import CoreML
import Foundation
import Vision

/// 参数化 SCRFD Core ML 检测器（500m / 10G 共用解码逻辑）。
final class SCRFDCoreMLFaceDetector: FaceDetectorProtocol {
    struct Descriptor {
        let isBundled: () -> Bool
        let modelURL: () -> URL?
        let metaURL: () -> URL?
    }

    private let descriptor: Descriptor
    private let queue = DispatchQueue(label: "com.qitengfei.LocalDouyin.scrfd-detector")
    private var model: MLModel?
    private var config = SCRFDPostProcessor.Config.default
    private var loadAttempted = false

    init(descriptor: Descriptor) {
        self.descriptor = descriptor
    }

    var isAvailable: Bool {
        descriptor.isBundled()
    }

    func detectFaces(in cgImage: CGImage) throws -> [FaceDetectionResult] {
        try queue.sync {
            try detectFacesLocked(in: cgImage)
        }
    }

    private func detectFacesLocked(in cgImage: CGImage) throws -> [FaceDetectionResult] {
        guard loadModelIfNeeded(), let model else {
            return try FaceDetectionService.detectFaces(in: cgImage)
        }

        let sourceSize = CGSize(width: cgImage.width, height: cgImage.height)
        let letterbox = letterboxPlan(sourceSize: sourceSize)
        guard let input = preprocess(
            cgImage: cgImage,
            letterbox: letterbox,
            mean: Float(FaceModelBundle.scrfdMean),
            std: Float(FaceModelBundle.scrfdStd)
        ) else {
            return try FaceDetectionService.detectFaces(in: cgImage)
        }

        let provider = try MLDictionaryFeatureProvider(dictionary: [config.inputFeatureName: input])
        let output = try model.prediction(from: provider)
        let scales = extractScaleTensors(from: output)
        guard !scales.isEmpty else {
            return try FaceDetectionService.detectFaces(in: cgImage)
        }

        let raw = SCRFDPostProcessor.decode(
            scales: scales,
            config: config,
            letterboxScale: letterbox.scale,
            sourceImageSize: sourceSize
        )
        guard !raw.isEmpty else {
            return try FaceDetectionService.detectFaces(in: cgImage)
        }

        return raw.map { detection in
            let visionBox = visionNormalizedRect(from: detection.pixelRect, imageSize: sourceSize)
            let landmarks = FaceAlignmentService.landmarks(fromPixelKeypoints: detection.keypoints)
            return FaceDetectionResult(
                boundingBox: visionBox,
                captureQuality: min(1, max(0, detection.score)),
                observation: nil,
                scrfdLandmarks: landmarks
            )
        }
    }

    @discardableResult
    private func loadModelIfNeeded() -> Bool {
        if loadAttempted { return model != nil }
        loadAttempted = true

        guard let url = descriptor.modelURL() else { return false }
        if let metaURL = descriptor.metaURL(),
           let loaded = SCRFDPostProcessor.loadConfig(from: metaURL) {
            config = loaded
        }

        do {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .all
            let loaded = try MLModel(contentsOf: url, configuration: configuration)
            model = loaded
            reconcileInputFeatureName(using: loaded)
            return true
        } catch {
            model = nil
            return false
        }
    }

    private struct LetterboxPlan {
        let resizedSize: CGSize
        let scale: CGFloat
    }

    private func letterboxPlan(sourceSize: CGSize) -> LetterboxPlan {
        let target = CGSize(width: config.inputWidth, height: config.inputHeight)
        let imageRatio = sourceSize.height / max(sourceSize.width, 1)
        let modelRatio = target.height / target.width

        let resized: CGSize
        if imageRatio > modelRatio {
            let height = target.height
            let width = height / imageRatio
            resized = CGSize(width: width, height: height)
        } else {
            let width = target.width
            let height = width * imageRatio
            resized = CGSize(width: width, height: height)
        }

        let scale = resized.height / max(sourceSize.height, 1)
        return LetterboxPlan(resizedSize: resized, scale: scale)
    }

    private func preprocess(
        cgImage: CGImage,
        letterbox: LetterboxPlan,
        mean: Float,
        std: Float
    ) -> MLMultiArray? {
        let width = config.inputWidth
        let height = config.inputHeight
        guard let array = try? MLMultiArray(
            shape: [1, 3, NSNumber(value: height), NSNumber(value: width)],
            dataType: .float32
        ) else {
            return nil
        }

        guard let resized = resize(cgImage, to: letterbox.resizedSize),
              let canvas = paddedCanvas(
                image: resized,
                canvasSize: CGSize(width: width, height: height)
              ),
              let context = rgbContext(for: canvas) else {
            return nil
        }

        let bytes = context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4)
        guard let bytes else { return nil }

        let plane = width * height
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let r = (Float(bytes[offset]) - mean) / std
                let g = (Float(bytes[offset + 1]) - mean) / std
                let b = (Float(bytes[offset + 2]) - mean) / std
                let index = y * width + x
                array[index] = NSNumber(value: r)
                array[plane + index] = NSNumber(value: g)
                array[plane * 2 + index] = NSNumber(value: b)
            }
        }
        return array
    }

    private func reconcileInputFeatureName(using model: MLModel) {
        let names = model.modelDescription.inputDescriptionsByName.keys.sorted()
        guard !names.contains(config.inputFeatureName), let first = names.first else { return }
        config = config.replacingInputFeatureName(first)
    }

    private func extractScaleTensors(from output: MLFeatureProvider) -> [SCRFDPostProcessor.ScaleTensors] {
        let configured = extractScaleTensors(from: output, mappings: config.scaleOutputs)
        if !configured.isEmpty { return configured }
        return extractScaleTensorsByAnchorCount(from: output)
    }

    private func extractScaleTensors(
        from output: MLFeatureProvider,
        mappings: [SCRFDPostProcessor.ScaleOutputMapping]
    ) -> [SCRFDPostProcessor.ScaleTensors] {
        mappings.compactMap { mapping in
            guard let scoreArray = output.featureValue(for: mapping.score)?.multiArrayValue,
                  let boxArray = output.featureValue(for: mapping.box)?.multiArrayValue,
                  let kpsArray = output.featureValue(for: mapping.kps)?.multiArrayValue else {
                return nil
            }
            return SCRFDPostProcessor.ScaleTensors(
                scores: multiArrayToFloats(scoreArray, expectedCount: mapping.anchorCount),
                boxes: multiArrayToFloats(boxArray, expectedCount: mapping.anchorCount * 4),
                keypoints: multiArrayToFloats(kpsArray, expectedCount: mapping.anchorCount * 10),
                anchorCount: mapping.anchorCount
            )
        }
    }

    /// meta 中 tensor 名与 Core ML 输出不一致时，按元素数量匹配 score/box/kps。
    private func extractScaleTensorsByAnchorCount(from output: MLFeatureProvider) -> [SCRFDPostProcessor.ScaleTensors] {
        struct TensorInfo {
            let name: String
            let count: Int
            let array: MLMultiArray
        }

        let tensors: [TensorInfo] = output.featureNames.compactMap { name in
            guard let array = output.featureValue(for: name)?.multiArrayValue else { return nil }
            return TensorInfo(name: name, count: array.count, array: array)
        }

        let anchorCounts = config.strides.map { stride in
            (config.inputHeight / stride) * (config.inputWidth / stride) * config.numAnchors
        }

        return anchorCounts.compactMap { anchorCount in
            guard let score = tensors.first(where: { $0.count == anchorCount }),
                  let box = tensors.first(where: { $0.count == anchorCount * 4 && $0.name != score.name }),
                  let kps = tensors.first(where: { $0.count == anchorCount * 10 && $0.name != score.name && $0.name != box.name }) else {
                return nil
            }
            return SCRFDPostProcessor.ScaleTensors(
                scores: multiArrayToFloats(score.array, expectedCount: anchorCount),
                boxes: multiArrayToFloats(box.array, expectedCount: anchorCount * 4),
                keypoints: multiArrayToFloats(kps.array, expectedCount: anchorCount * 10),
                anchorCount: anchorCount
            )
        }
    }

    private func multiArrayToFloats(_ array: MLMultiArray, expectedCount: Int) -> [Float] {
        let count = min(expectedCount, array.count)
        var values = [Float](repeating: 0, count: count)
        for index in 0..<count {
            values[index] = array[index].floatValue
        }
        return values
    }

    private func visionNormalizedRect(from pixelRect: CGRect, imageSize: CGSize) -> NormalizedRect {
        NormalizedRect(
            x: pixelRect.minX / imageSize.width,
            y: 1 - (pixelRect.minY + pixelRect.height) / imageSize.height,
            width: pixelRect.width / imageSize.width,
            height: pixelRect.height / imageSize.height
        )
    }

    private func resize(_ image: CGImage, to size: CGSize) -> CGImage? {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0 else { return nil }

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private func paddedCanvas(image: CGImage, canvasSize: CGSize) -> CGImage? {
        let width = Int(canvasSize.width)
        let height = Int(canvasSize.height)
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    private func rgbContext(for image: CGImage) -> CGContext? {
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context
    }
}

enum SCRFDDetectors {
    static let scrfd500m = SCRFDCoreMLFaceDetector(
        descriptor: SCRFDCoreMLFaceDetector.Descriptor(
            isBundled: { FaceModelBundle.isSCRFCBundled },
            modelURL: { FaceModelBundle.scrfdModelURL() },
            metaURL: { FaceModelBundle.scrfdMetaURL() }
        )
    )

    static let scrfd10g = SCRFDCoreMLFaceDetector(
        descriptor: SCRFDCoreMLFaceDetector.Descriptor(
            isBundled: { FaceModelBundle.isSCRFD10GBundled },
            modelURL: { FaceModelBundle.scrfd10gModelURL() },
            metaURL: { FaceModelBundle.scrfd10gMetaURL() }
        )
    )
}
