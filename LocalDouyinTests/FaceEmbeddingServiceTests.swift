import XCTest
@testable import LocalDouyin

final class FaceEmbeddingServiceTests: XCTestCase {
    func testCosineDistanceRejectsMismatchedDimensions() {
        let short = Data(repeating: 0, count: MemoryLayout<Float>.size * 3)
        let long = Data(repeating: 0, count: MemoryLayout<Float>.size * 512)
        XCTAssertEqual(
            PersonMergeService.cosineDistance(short, long),
            .greatestFiniteMagnitude
        )
    }

    func testEmbeddingBackendSchemaVersionsAreDistinct() {
        XCTAssertNotEqual(
            FaceEmbeddingBackend.featurePrint.schemaVersion,
            FaceEmbeddingBackend.arcFace.schemaVersion
        )
        XCTAssertNotEqual(
            FaceEmbeddingBackend.arcFace.schemaVersion,
            FaceEmbeddingBackend.inspireFace.schemaVersion
        )
    }

    func testDefaultThresholdFollowsSelectedBackend() {
        let defaults = UserDefaults.standard
        let thresholdKey = "person_library_match_threshold"
        let marginKey = "person_library_ambiguous_match_margin"
        let backendKey = "person_library_embedding_backend"
        let savedThreshold = defaults.object(forKey: thresholdKey)
        let savedMargin = defaults.object(forKey: marginKey)
        let savedBackend = defaults.string(forKey: backendKey)

        defaults.removeObject(forKey: thresholdKey)
        defaults.removeObject(forKey: marginKey)
        defaults.set(FaceEmbeddingBackend.arcFace.rawValue, forKey: backendKey)

        XCTAssertEqual(
            PersonLibraryPreferences.matchThreshold,
            FaceEmbeddingBackend.arcFace.defaultMatchThreshold
        )
        XCTAssertEqual(
            PersonLibraryPreferences.ambiguousMatchMargin,
            FaceEmbeddingBackend.arcFace.defaultAmbiguousMatchMargin
        )

        if let savedThreshold {
            defaults.set(savedThreshold, forKey: thresholdKey)
        } else {
            defaults.removeObject(forKey: thresholdKey)
        }
        if let savedMargin {
            defaults.set(savedMargin, forKey: marginKey)
        } else {
            defaults.removeObject(forKey: marginKey)
        }
        if let savedBackend {
            defaults.set(savedBackend, forKey: backendKey)
        } else {
            defaults.removeObject(forKey: backendKey)
        }
    }
}
