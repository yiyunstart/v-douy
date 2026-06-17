import CoreGraphics
import Foundation
import OnnxRuntimeBindings
import UIKit

final class NudeNetDetector {
    static let shared = NudeNetDetector()

    private let queue = DispatchQueue(label: "com.qitengfei.LocalDouyin.nudenet")
    private var env: ORTEnv?
    private var yoloSession: ORTSession?
    private var nmsSession: ORTSession?
    private var loadAttempted = false
    private(set) var statusMessage = "未加载"

    var isModelReady: Bool { yoloSession != nil && nmsSession != nil }

    private init() {}

    func detect(in cgImage: CGImage) throws -> [NsfwDetection] {
        loadModelsIfNeeded()
        guard let yoloSession, let nmsSession else { return [] }

        let prepared = try preprocess(cgImage: cgImage)
        let minConfidence = ContentSafetyPreferences.detectionConfidence

        let detectionOutput = try runYolo(
            session: yoloSession,
            input: prepared.inputData
        )
        guard yoloHasCandidates(detectionOutput, scoreThreshold: minConfidence) else {
            return []
        }
        let selected: [Float]
        do {
            selected = try runNMS(
                session: nmsSession,
                detection: detectionOutput,
                scoreThreshold: minConfidence
            )
        } catch {
            // CoreML EP 在 NMS 输入 shape {0,3} 时会失败；视为本帧无命中。
            return []
        }

        return postprocess(
            selected: selected,
            globalRatio: prepared.globalRatio,
            imageWidth: prepared.imageWidth,
            imageHeight: prepared.imageHeight
        )
    }

    private func loadModelsIfNeeded() {
        if yoloSession != nil && nmsSession != nil { return }
        if loadAttempted { return }
        loadAttempted = true

        guard let detectorURL = NudeNetModelBundle.detectorURL(),
              let nmsURL = NudeNetModelBundle.nmsURL() else {
            statusMessage = "模型未安装（运行 scripts/download_and_convert_nudenet.sh）"
            return
        }

        do {
            let env = try ORTEnv(loggingLevel: .warning)

            let yoloOptions = try ORTSessionOptions()
            try yoloOptions.setIntraOpNumThreads(1)
            if ORTIsCoreMLExecutionProviderAvailable() {
                let coreMLOptions = ORTCoreMLExecutionProviderOptions()
                coreMLOptions.enableOnSubgraphs = true
                try yoloOptions.appendCoreMLExecutionProvider(with: coreMLOptions)
            }

            // NMS 子图含动态 shape，CoreML EP 在 0 候选时会崩溃；仅 YOLO 走 CoreML。
            let nmsOptions = try ORTSessionOptions()
            try nmsOptions.setIntraOpNumThreads(1)

            let yolo = try ORTSession(
                env: env,
                modelPath: detectorURL.path,
                sessionOptions: yoloOptions
            )
            let nms = try ORTSession(
                env: env,
                modelPath: nmsURL.path,
                sessionOptions: nmsOptions
            )

            self.env = env
            self.yoloSession = yolo
            self.nmsSession = nms
            statusMessage = "就绪"
        } catch {
            statusMessage = "模型加载失败"
        }
    }

    private struct PreparedInput {
        let inputData: [Float]
        let globalRatio: Float
        let imageWidth: Int
        let imageHeight: Int
    }

    private func preprocess(cgImage: CGImage) throws -> PreparedInput {
        let width = cgImage.width
        let height = cgImage.height
        let maxSize = max(width, height)
        let globalRatio = Float(maxSize) / 320.0

        guard let rgb = cgImage.rgb888Buffer() else {
            throw ContentSafetyDetectionError.preprocessFailed
        }

        var padded = [UInt8](repeating: 255, count: maxSize * maxSize * 3)
        for row in 0..<height {
            let srcStart = row * width * 3
            let dstStart = row * maxSize * 3
            padded.replaceSubrange(
                dstStart..<(dstStart + width * 3),
                with: rgb[srcStart..<(srcStart + width * 3)]
            )
        }

        let resized = resizeRGB888(
            source: padded,
            sourceSize: maxSize,
            targetSize: 320
        )

        var inputData = [Float](repeating: 0, count: 3 * 320 * 320)
        for y in 0..<320 {
            for x in 0..<320 {
                let pixel = (y * 320 + x) * 3
                let r = Float(resized[pixel]) / 255.0
                let g = Float(resized[pixel + 1]) / 255.0
                let b = Float(resized[pixel + 2]) / 255.0
                inputData[0 * 320 * 320 + y * 320 + x] = r
                inputData[1 * 320 * 320 + y * 320 + x] = g
                inputData[2 * 320 * 320 + y * 320 + x] = b
            }
        }

        return PreparedInput(
            inputData: inputData,
            globalRatio: globalRatio,
            imageWidth: width,
            imageHeight: height
        )
    }

    private func runYolo(session: ORTSession, input: [Float]) throws -> [Float] {
        var mutableInput = input
        let inputData = mutableInput.withUnsafeMutableBytes { rawBuffer in
            NSMutableData(
                bytes: rawBuffer.baseAddress,
                length: rawBuffer.count
            )
        }

        let inputTensor = try ORTValue(
            tensorData: inputData,
            elementType: .float,
            shape: [1, 3, 320, 320]
        )

        let outputs = try session.run(
            withInputs: ["images": inputTensor],
            outputNames: ["output0"],
            runOptions: nil
        )

        guard let outputTensor = outputs["output0"] else {
            throw ContentSafetyDetectionError.inferenceFailed
        }

        let outputData = try outputTensor.tensorData()
        let count = outputData.length / MemoryLayout<Float>.size
        return Data(referencing: outputData).withUnsafeBytes { rawBuffer in
            Array(rawBuffer.bindMemory(to: Float.self).prefix(count))
        }
    }

    /// YOLO 输出 [1, 22, 2100]：每 anchor 4 bbox + 18 class；无候选则跳过 NMS。
    private func yoloHasCandidates(_ detection: [Float], scoreThreshold: Float) -> Bool {
        let numAnchors = 2100
        let channels = 22
        guard detection.count >= numAnchors * channels else { return false }

        for anchor in 0..<numAnchors {
            let base = anchor * channels
            for classIndex in 4..<channels {
                if detection[base + classIndex] >= scoreThreshold {
                    return true
                }
            }
        }
        return false
    }

    private func runNMS(
        session: ORTSession,
        detection: [Float],
        scoreThreshold: Float
    ) throws -> [Float] {
        var mutableDetection = detection
        let detectionData = mutableDetection.withUnsafeMutableBytes { rawBuffer in
            NSMutableData(
                bytes: rawBuffer.baseAddress,
                length: rawBuffer.count
            )
        }

        let detectionTensor = try ORTValue(
            tensorData: detectionData,
            elementType: .float,
            shape: [1, 22, 2100]
        )

        var config: [Float] = [100, 0.45, scoreThreshold]
        let configData = config.withUnsafeMutableBytes { rawBuffer in
            NSMutableData(
                bytes: rawBuffer.baseAddress,
                length: rawBuffer.count
            )
        }
        let configTensor = try ORTValue(
            tensorData: configData,
            elementType: .float,
            shape: [3]
        )

        let outputs = try session.run(
            withInputs: [
                "detection": detectionTensor,
                "config": configTensor,
            ],
            outputNames: ["selected"],
            runOptions: nil
        )

        guard let outputTensor = outputs["selected"] else {
            throw ContentSafetyDetectionError.inferenceFailed
        }

        let outputData = try outputTensor.tensorData()
        let count = outputData.length / MemoryLayout<Float>.size
        return Data(referencing: outputData).withUnsafeBytes { rawBuffer in
            Array(rawBuffer.bindMemory(to: Float.self).prefix(count))
        }
    }

    private func postprocess(
        selected: [Float],
        globalRatio: Float,
        imageWidth: Int,
        imageHeight: Int
    ) -> [NsfwDetection] {
        guard selected.count >= 22 else { return [] }

        let numDetections = selected.count / 22
        var detections: [NsfwDetection] = []
        detections.reserveCapacity(numDetections)

        for index in 0..<numDetections {
            let offset = index * 22
            let cx = selected[offset] * globalRatio
            let cy = selected[offset + 1] * globalRatio
            let boxWidth = selected[offset + 2] * globalRatio
            let boxHeight = selected[offset + 3] * globalRatio

            let classScores = Array(selected[(offset + 4)..<(offset + 22)])
            guard let bestIndex = classScores.indices.max(by: { classScores[$0] < classScores[$1] }) else {
                continue
            }
            let confidence = classScores[bestIndex]
            guard confidence >= ContentSafetyPreferences.detectionConfidence else { continue }

            let label = NudeNetClassLabels.ordered[bestIndex]
            guard ContentSafetyPreferences.isNudeNetClassEnabled(label) else { continue }
            let x1 = cx - 0.5 * boxWidth
            let y1Top = cy - 0.5 * boxHeight
            let x2 = x1 + boxWidth
            let y2Top = y1Top + boxHeight

            let normalized = visionNormalizedRect(
                x1: x1,
                y2Top: y2Top,
                width: boxWidth,
                height: boxHeight,
                imageWidth: imageWidth,
                imageHeight: imageHeight
            )

            detections.append(
                NsfwDetection(
                    label: label,
                    confidence: confidence,
                    box: normalized
                )
            )
        }

        return detections.sorted { $0.confidence > $1.confidence }
    }

    private func visionNormalizedRect(
        x1: Float,
        y2Top: Float,
        width: Float,
        height: Float,
        imageWidth: Int,
        imageHeight: Int
    ) -> NormalizedRect {
        let imageW = CGFloat(imageWidth)
        let imageH = CGFloat(imageHeight)
        let normWidth = CGFloat(width) / imageW
        let normHeight = CGFloat(height) / imageH
        let normX = CGFloat(x1) / imageW
        let normY = 1 - CGFloat(y2Top) / imageH

        return NormalizedRect(
            x: normX,
            y: normY,
            width: normWidth,
            height: normHeight
        )
    }

    private func resizeRGB888(source: [UInt8], sourceSize: Int, targetSize: Int) -> [UInt8] {
        var output = [UInt8](repeating: 255, count: targetSize * targetSize * 3)
        for y in 0..<targetSize {
            let srcY = y * sourceSize / targetSize
            for x in 0..<targetSize {
                let srcX = x * sourceSize / targetSize
                let srcIndex = (srcY * sourceSize + srcX) * 3
                let dstIndex = (y * targetSize + x) * 3
                output[dstIndex] = source[srcIndex]
                output[dstIndex + 1] = source[srcIndex + 1]
                output[dstIndex + 2] = source[srcIndex + 2]
            }
        }
        return output
    }
}

enum ContentSafetyDetectionError: Error {
    case preprocessFailed
    case inferenceFailed
}

private extension CGImage {
    func rgb888Buffer() -> [UInt8]? {
        let width = width
        let height = height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))

        var rgb = [UInt8]()
        rgb.reserveCapacity(width * height * 3)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            rgb.append(pixels[index])
            rgb.append(pixels[index + 1])
            rgb.append(pixels[index + 2])
        }
        return rgb
    }
}
