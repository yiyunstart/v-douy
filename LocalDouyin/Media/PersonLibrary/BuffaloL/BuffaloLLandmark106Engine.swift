import CoreGraphics
import CoreML
import Foundation

/// buffalo_l · 2d106det：106 点人脸关键点（实验）。
enum BuffaloLLandmark106Engine {
    struct Result: Sendable {
        let points: [CGPoint]
    }

    private static let queue = DispatchQueue(label: "com.qitengfei.LocalDouyin.buffalo-l.landmark106")
    private static var model: MLModel?
    private static var inputFeatureName = "data"
    private static var outputFeatureName = "linear_0"
    private static var inputSize = CGSize(width: 192, height: 192)
    private static var loadAttempted = false

    static var isAvailable: Bool {
        FaceModelBundle.isLandmark106Bundled
    }

    static func inferLandmarks(in cgImage: CGImage, faceBox: NormalizedRect) -> Result? {
        guard PersonLibraryPreferences.experimentalBuffaloLLandmarksEnabled,
              isAvailable else {
            return nil
        }
        return queue.sync {
            inferLandmarksLocked(in: cgImage, faceBox: faceBox)
        }
    }

    /// 从 106 点提取 ArcFace 对齐用 5 点（InsightFace 常用索引）。
    static func alignmentLandmarks(from106 points: [CGPoint]) -> FaceAlignmentService.LandmarkPoints? {
        guard points.count >= 106 else { return nil }
        let indices = [38, 88, 86, 52, 61]
        let selected = indices.map { points[$0] }
        return FaceAlignmentService.landmarks(fromPixelKeypoints: selected)
    }

    private static func inferLandmarksLocked(in cgImage: CGImage, faceBox: NormalizedRect) -> Result? {
        guard loadModelIfNeeded(), let model else { return nil }

        let imageWidth = CGFloat(cgImage.width)
        let imageHeight = CGFloat(cgImage.height)
        let pixelRect = faceBox.pixelRect(imageWidth: imageWidth, imageHeight: imageHeight)
        let expanded = expandRect(pixelRect, scale: 1.25, imageSize: CGSize(width: imageWidth, height: imageHeight))
        guard let crop = crop(cgImage, rect: expanded),
              let input = preprocess(crop: crop, mean: 127.5, std: 128) else {
            return nil
        }

        do {
            let provider = try MLDictionaryFeatureProvider(dictionary: [inputFeatureName: input])
            let output = try model.prediction(from: provider)
            guard let array = output.featureValue(for: outputFeatureName)?.multiArrayValue else {
                return nil
            }
            var points: [CGPoint] = []
            points.reserveCapacity(106)
            for index in 0..<106 {
                let x = CGFloat(array[index * 2].floatValue) / inputSize.width * expanded.width + expanded.minX
                let y = CGFloat(array[index * 2 + 1].floatValue) / inputSize.height * expanded.height + expanded.minY
                points.append(
                    CGPoint(
                        x: min(max(0, x), imageWidth),
                        y: min(max(0, y), imageHeight)
                    )
                )
            }
            return Result(points: points)
        } catch {
            return nil
        }
    }

    @discardableResult
    private static func loadModelIfNeeded() -> Bool {
        if loadAttempted { return model != nil }
        loadAttempted = true

        guard let url = FaceModelBundle.landmark106ModelURL() else { return false }
        if let metaURL = FaceModelBundle.landmark106MetaURL(),
           let data = try? Data(contentsOf: metaURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            inputFeatureName = json["coremlInputName"] as? String ?? inputFeatureName
            if let outputs = json["coremlOutputNames"] as? [String], let first = outputs.first {
                outputFeatureName = first
            }
            let width = json["inputWidth"] as? Int ?? 192
            let height = json["inputHeight"] as? Int ?? 192
            inputSize = CGSize(width: width, height: height)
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

    private static func expandRect(_ rect: CGRect, scale: CGFloat, imageSize: CGSize) -> CGRect {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let size = CGSize(width: rect.width * scale, height: rect.height * scale)
        var expanded = CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
        expanded.origin.x = max(0, expanded.origin.x)
        expanded.origin.y = max(0, expanded.origin.y)
        expanded.size.width = min(expanded.width, imageSize.width - expanded.origin.x)
        expanded.size.height = min(expanded.height, imageSize.height - expanded.origin.y)
        return expanded
    }

    private static func crop(_ image: CGImage, rect: CGRect) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let clamped = rect.intersection(bounds)
        guard clamped.width > 1, clamped.height > 1 else { return nil }
        return image.cropping(to: clamped)
    }

    private static func preprocess(crop: CGImage, mean: Float, std: Float) -> MLMultiArray? {
        let width = Int(inputSize.width)
        let height = Int(inputSize.height)
        guard let resized = resize(crop, to: inputSize),
              let array = try? MLMultiArray(
                shape: [1, 3, NSNumber(value: height), NSNumber(value: width)],
                dataType: .float32
              ),
              let context = rgbContext(for: resized),
              let bytes = context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4) else {
            return nil
        }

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

    private static func resize(_ image: CGImage, to size: CGSize) -> CGImage? {
        let width = Int(size.width.rounded())
        let height = Int(size.height.rounded())
        guard width > 0, height > 0,
              let context = CGContext(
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

    private static func rgbContext(for image: CGImage) -> CGContext? {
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

private extension NormalizedRect {
    func pixelRect(imageWidth: CGFloat, imageHeight: CGFloat) -> CGRect {
        CGRect(
            x: x * imageWidth,
            y: (1 - y - height) * imageHeight,
            width: width * imageWidth,
            height: height * imageHeight
        )
    }
}
