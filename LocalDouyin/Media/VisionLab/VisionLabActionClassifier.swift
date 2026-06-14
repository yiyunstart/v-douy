import CoreML
import Foundation
import Vision

final class VisionLabActionClassifier {
    struct Status: Sendable {
        let isModelLoaded: Bool
        let windowSize: Int
        let filledFrames: Int
    }

    private var model: MLModel?
    private var poseWindow: [VNHumanBodyPoseObservation?] = []
    private var windowSize = 60

    init() {
        loadModelIfNeeded()
    }

    var status: Status {
        Status(
            isModelLoaded: model != nil,
            windowSize: windowSize,
            filledFrames: poseWindow.count
        )
    }

    func reset() {
        poseWindow.removeAll()
    }

    func ingest(observation: VNHumanBodyPoseObservation?) -> [VisionLabActionPrediction] {
        guard VisionLabPreferences.actionClassifierEnabled, model != nil else { return [] }

        poseWindow.append(observation)
        if poseWindow.count > windowSize {
            poseWindow.removeFirst(poseWindow.count - windowSize)
        }

        guard poseWindow.count == windowSize else { return [] }
        return predictCurrentWindow()
    }

    private func loadModelIfNeeded() {
        guard model == nil else { return }
        guard let url = Bundle.main.url(forResource: "ExerciseClassifier", withExtension: "mlmodelc") else {
            return
        }
        do {
            let loaded = try MLModel(contentsOf: url)
            model = loaded
            windowSize = Self.inferWindowSize(from: loaded.modelDescription) ?? 60
            poseWindow.reserveCapacity(windowSize)
        } catch {
            model = nil
        }
    }

    private func predictCurrentWindow() -> [VisionLabActionPrediction] {
        guard let model else { return [] }

        do {
            let arrays: [MLMultiArray] = try poseWindow.map { observation in
                guard let observation else {
                    return try zeroPoseMultiArray()
                }
                return try observation.keypointsMultiArray()
            }

            let input = MLMultiArray(
                concatenating: arrays,
                axis: 0,
                dataType: .double
            )

            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "poses": MLFeatureValue(multiArray: input),
            ])
            let output = try model.prediction(from: provider)
            return rankedPredictions(from: output)
        } catch {
            return []
        }
    }

    private func rankedPredictions(from output: MLFeatureProvider) -> [VisionLabActionPrediction] {
        let label = output.featureValue(for: "label")?.stringValue ?? ""
        let probabilities = output.featureValue(for: "labelProbabilities")?.dictionaryValue as? [String: Double] ?? [:]

        let sorted = probabilities
            .sorted { $0.value > $1.value }
            .prefix(VisionLabPreferences.actionShowTop3 ? 3 : 1)
            .map { VisionLabActionPrediction(label: $0.key, confidence: $0.value) }

        if !sorted.isEmpty {
            return Array(sorted)
        }

        guard !label.isEmpty else { return [] }
        return [
            VisionLabActionPrediction(
                label: label,
                confidence: probabilities[label] ?? 0
            ),
        ]
    }

    private static func inferWindowSize(from description: MLModelDescription) -> Int? {
        for input in description.inputDescriptionsByName.values {
            guard let constraint = input.multiArrayConstraint,
                  !constraint.shape.isEmpty else { continue }
            return Int(truncating: constraint.shape[0])
        }
        return nil
    }

    private func zeroPoseMultiArray() throws -> MLMultiArray {
        let array = try MLMultiArray(shape: [1, 3, 18], dataType: .double)
        for index in 0..<array.count {
            array[index] = 0
        }
        return array
    }
}
