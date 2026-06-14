import Foundation

enum NudeNetModelBundle {
    private static let detectorName = "NudeNet320n"
    private static let nmsName = "NudeNetNMS"

    static func detectorURL() -> URL? {
        Bundle.main.url(forResource: detectorName, withExtension: "onnx")
    }

    static func nmsURL() -> URL? {
        Bundle.main.url(forResource: nmsName, withExtension: "onnx")
    }
}
