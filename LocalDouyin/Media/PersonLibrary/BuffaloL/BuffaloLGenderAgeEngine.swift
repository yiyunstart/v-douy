import CoreGraphics
import CoreML
import Foundation

/// buffalo_l · genderage：性别 / 年龄估计（实验，不参与 Re-ID）。
enum BuffaloLGenderAgeEngine {
    enum Gender: String, Sendable {
        case female
        case male
    }

    struct Result: Sendable {
        let gender: Gender
        let ageEstimate: Int
    }

    private static let queue = DispatchQueue(label: "com.qitengfei.LocalDouyin.buffalo-l.genderage")
    private static var model: MLModel?
    private static var inputFeatureName = "data"
    private static var outputFeatureName = "var_771"
    private static var inputSize = CGSize(width: 96, height: 96)
    private static var loadAttempted = false

    static var isAvailable: Bool {
        FaceModelBundle.isGenderAgeBundled
    }

    static func infer(fromAlignedFace aligned: CGImage) -> Result? {
        guard PersonLibraryPreferences.experimentalBuffaloLGenderAgeEnabled,
              isAvailable else {
            return nil
        }
        return queue.sync {
            inferLocked(fromAlignedFace: aligned)
        }
    }

    private static func inferLocked(fromAlignedFace aligned: CGImage) -> Result? {
        guard loadModelIfNeeded(), let model else { return nil }
        guard let input = preprocess(crop: aligned, mean: 127.5, std: 128) else { return nil }

        do {
            let provider = try MLDictionaryFeatureProvider(dictionary: [inputFeatureName: input])
            let output = try model.prediction(from: provider)
            guard let array = output.featureValue(for: outputFeatureName)?.multiArrayValue,
                  array.count >= 3 else {
                return nil
            }
            let femaleScore = array[0].floatValue
            let maleScore = array[1].floatValue
            let ageNorm = array[2].floatValue
            let gender: Gender = maleScore > femaleScore ? .male : .female
            let age = max(0, min(100, Int((ageNorm * 100).rounded())))
            return Result(gender: gender, ageEstimate: age)
        } catch {
            return nil
        }
    }

    @discardableResult
    private static func loadModelIfNeeded() -> Bool {
        if loadAttempted { return model != nil }
        loadAttempted = true

        guard let url = FaceModelBundle.genderAgeModelURL() else { return false }
        if let metaURL = FaceModelBundle.genderAgeMetaURL(),
           let data = try? Data(contentsOf: metaURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            inputFeatureName = json["coremlInputName"] as? String ?? inputFeatureName
            if let outputs = json["coremlOutputNames"] as? [String], let first = outputs.first {
                outputFeatureName = first
            }
            let width = json["inputWidth"] as? Int ?? 96
            let height = json["inputHeight"] as? Int ?? 96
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
