import CoreGraphics
import Foundation

/// InsightFace SCRFD-500m 解码 + NMS（对齐 `insightface.model_zoo.scrfd`）。
enum SCRFDPostProcessor {
    struct ScaleOutputMapping: Sendable {
        let score: String
        let box: String
        let kps: String
        let anchorCount: Int
    }

    struct Config: Sendable {
        let inputWidth: Int
        let inputHeight: Int
        let scoreThreshold: Float
        let nmsThreshold: Float
        let maxDetections: Int
        let strides: [Int]
        let numAnchors: Int
        let inputFeatureName: String
        let scaleOutputs: [ScaleOutputMapping]

        static let `default` = Config(
            inputWidth: 640,
            inputHeight: 640,
            scoreThreshold: 0.45,
            nmsThreshold: 0.4,
            maxDetections: 32,
            strides: [8, 16, 32],
            numAnchors: 2,
            inputFeatureName: "input_1",
            scaleOutputs: [
                ScaleOutputMapping(score: "var_672", box: "var_686", kps: "var_700", anchorCount: 12800),
                ScaleOutputMapping(score: "var_798", box: "var_812", kps: "var_826", anchorCount: 3200),
                ScaleOutputMapping(score: "var_924", box: "var_938", kps: "var_952", anchorCount: 800),
            ]
        )

        func replacingInputFeatureName(_ name: String) -> Config {
            Config(
                inputWidth: inputWidth,
                inputHeight: inputHeight,
                scoreThreshold: scoreThreshold,
                nmsThreshold: nmsThreshold,
                maxDetections: maxDetections,
                strides: strides,
                numAnchors: numAnchors,
                inputFeatureName: name,
                scaleOutputs: scaleOutputs
            )
        }
    }

    struct RawDetection: Sendable {
        let pixelRect: CGRect
        let score: Float
        let keypoints: [CGPoint]
    }

    struct ScaleTensors: Sendable {
        let scores: [Float]
        let boxes: [Float]
        let keypoints: [Float]
        let anchorCount: Int
    }

    static func decode(
        scales: [ScaleTensors],
        config: Config,
        letterboxScale: CGFloat,
        sourceImageSize: CGSize
    ) -> [RawDetection] {
        var candidates: [RawDetection] = []

        for (index, strideSize) in config.strides.enumerated() {
            guard index < scales.count else { break }
            let tensors = scales[index]
            let featureHeight = config.inputHeight / strideSize
            let featureWidth = config.inputWidth / strideSize
            let anchors = anchorCenters(
                height: featureHeight,
                width: featureWidth,
                stride: strideSize,
                numAnchors: config.numAnchors
            )
            guard anchors.count == tensors.anchorCount else { continue }

            let strideScale = CGFloat(strideSize)
            for anchorIndex in 0..<tensors.anchorCount {
                let score = tensors.scores[anchorIndex]
                guard score >= config.scoreThreshold else { continue }

                let boxOffset = anchorIndex * 4
                let distances = (
                    CGFloat(tensors.boxes[boxOffset]) * strideScale,
                    CGFloat(tensors.boxes[boxOffset + 1]) * strideScale,
                    CGFloat(tensors.boxes[boxOffset + 2]) * strideScale,
                    CGFloat(tensors.boxes[boxOffset + 3]) * strideScale
                )
                let center = anchors[anchorIndex]
                let x1 = (center.x - distances.0) / letterboxScale
                let y1 = (center.y - distances.1) / letterboxScale
                let x2 = (center.x + distances.2) / letterboxScale
                let y2 = (center.y + distances.3) / letterboxScale

                let clamped = clampRect(
                    CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1),
                    imageSize: sourceImageSize
                )
                guard clamped.width > 1, clamped.height > 1 else { continue }

                var points: [CGPoint] = []
                let kpsOffset = anchorIndex * 10
                for kpIndex in Swift.stride(from: 0, to: 10, by: 2) {
                    let px = (center.x + CGFloat(tensors.keypoints[kpsOffset + kpIndex]) * strideScale) / letterboxScale
                    let py = (center.y + CGFloat(tensors.keypoints[kpsOffset + kpIndex + 1]) * strideScale) / letterboxScale
                    points.append(
                        CGPoint(
                            x: min(max(0, px), sourceImageSize.width),
                            y: min(max(0, py), sourceImageSize.height)
                        )
                    )
                }
                guard points.count == 5 else { continue }

                candidates.append(
                    RawDetection(pixelRect: clamped, score: score, keypoints: points)
                )
            }
        }

        let kept = nonMaxSuppression(candidates, threshold: config.nmsThreshold)
        return Array(kept.prefix(config.maxDetections))
    }

    static func loadConfig(from url: URL) -> Config? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let width = json["inputWidth"] as? Int ?? 640
        let height = json["inputHeight"] as? Int ?? 640
        let score = json["scoreThreshold"] as? Double ?? 0.45
        let nms = json["nmsThreshold"] as? Double ?? 0.4
        let maxDet = json["maxDetections"] as? Int ?? 32
        let strides = json["strides"] as? [Int] ?? [8, 16, 32]
        let inputFeatureName = json["coremlInputName"] as? String ?? "input_1"
        let scaleOutputs = parseScaleOutputs(json) ?? Config.default.scaleOutputs
        return Config(
            inputWidth: width,
            inputHeight: height,
            scoreThreshold: Float(score),
            nmsThreshold: Float(nms),
            maxDetections: maxDet,
            strides: strides,
            numAnchors: json["numAnchors"] as? Int ?? 2,
            inputFeatureName: inputFeatureName,
            scaleOutputs: scaleOutputs
        )
    }

    private static func parseScaleOutputs(_ json: [String: Any]) -> [ScaleOutputMapping]? {
        guard let scales = json["scaleOutputs"] as? [[String: Any]], !scales.isEmpty else {
            return nil
        }
        return scales.compactMap { entry in
            guard let score = entry["score"] as? String,
                  let box = entry["box"] as? String,
                  let kps = entry["kps"] as? String,
                  let anchorCount = entry["anchorCount"] as? Int else {
                return nil
            }
            return ScaleOutputMapping(score: score, box: box, kps: kps, anchorCount: anchorCount)
        }
    }

    // MARK: - Geometry

    private static func anchorCenters(height: Int, width: Int, stride: Int, numAnchors: Int) -> [CGPoint] {
        var centers: [CGPoint] = []
        centers.reserveCapacity(height * width * numAnchors)
        for y in 0..<height {
            for x in 0..<width {
                let center = CGPoint(x: CGFloat(x * stride), y: CGFloat(y * stride))
                for _ in 0..<numAnchors {
                    centers.append(center)
                }
            }
        }
        return centers
    }

    private static func clampRect(_ rect: CGRect, imageSize: CGSize) -> CGRect {
        var result = rect.standardized
        result.origin.x = max(0, min(result.origin.x, imageSize.width - 1))
        result.origin.y = max(0, min(result.origin.y, imageSize.height - 1))
        result.size.width = min(result.width, imageSize.width - result.origin.x)
        result.size.height = min(result.height, imageSize.height - result.origin.y)
        return result
    }

    private static func nonMaxSuppression(_ detections: [RawDetection], threshold: Float) -> [RawDetection] {
        let sorted = detections.sorted { $0.score > $1.score }
        var kept: [RawDetection] = []

        for candidate in sorted {
            let overlapsExisting = kept.contains { intersectionOverUnion(candidate.pixelRect, $0.pixelRect) > threshold }
            if !overlapsExisting {
                kept.append(candidate)
            }
        }
        return kept
    }

    private static func intersectionOverUnion(_ a: CGRect, _ b: CGRect) -> Float {
        let intersection = a.intersection(b)
        guard !intersection.isNull else { return 0 }
        let interArea = Float(intersection.width * intersection.height)
        let unionArea = Float(a.width * a.height + b.width * b.height) - interArea
        guard unionArea > 0 else { return 0 }
        return interArea / unionArea
    }
}
