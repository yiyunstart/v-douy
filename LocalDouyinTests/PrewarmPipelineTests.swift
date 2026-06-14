import XCTest
@testable import LocalDouyin

final class PrewarmPipelineTests: XCTestCase {
    func testStageMapping() {
        let pipeline = PrewarmPipeline()

        XCTAssertEqual(pipeline.stage(forDistance: 0), .play)
        XCTAssertEqual(pipeline.stage(forDistance: 1), .prepare)
        XCTAssertEqual(pipeline.stage(forDistance: 2), .metadata)
        XCTAssertEqual(pipeline.stage(forDistance: 5), .metadata)
    }
}
