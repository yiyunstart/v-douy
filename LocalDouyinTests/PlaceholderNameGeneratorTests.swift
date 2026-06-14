import XCTest
@testable import LocalDouyin

final class PlaceholderNameGeneratorTests: XCTestCase {
    func testStableNameForSamePersonID() {
        let id = UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-EF1234567890")!
        let first = PlaceholderNameGenerator.name(for: id)
        let second = PlaceholderNameGenerator.name(for: id)

        XCTAssertEqual(first, second)
    }

    func testDifferentPersonIDsProduceDifferentNames() {
        let left = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let right = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

        XCTAssertNotEqual(
            PlaceholderNameGenerator.name(for: left),
            PlaceholderNameGenerator.name(for: right)
        )
    }

    func testNameDoesNotUseNumberedPlaceholder() {
        let ids = (0..<32).map { index in
            UUID(uuidString: String(format: "00000000-0000-4000-8000-%012X", index))!
        }

        for id in ids {
            let name = PlaceholderNameGenerator.name(for: id)
            XCTAssertFalse(name.contains("人物"))
            XCTAssertFalse(name.range(of: #"\d+"#, options: .regularExpression) != nil)
        }
    }
}
