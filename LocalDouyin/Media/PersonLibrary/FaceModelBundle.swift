import Foundation

/// 安装包内人脸模型资源定位（Copy Bundle Resources）。
enum FaceModelBundle {
    static let arcFaceModelName = "ArcFaceMBF"
    /// InspireFace SDK 需要 **tar 资源包文件** 路径（如官方 `test_res/pack/Pikachu`），不是解压目录。
    static let inspireFaceArchiveName = "InspireFacePikachu"

    /// Xcode 编译后 Core ML 包为 `.mlmodelc`；源码/预览可能仍为 `.mlpackage`。
    static func arcFaceModelURL() -> URL? {
        if let compiled = Bundle.main.url(forResource: arcFaceModelName, withExtension: "mlmodelc") {
            return compiled
        }
        return Bundle.main.url(forResource: arcFaceModelName, withExtension: "mlpackage")
    }

    static var isArcFaceBundled: Bool {
        arcFaceModelURL() != nil
    }

    static func inspireFaceResourcePath() -> String? {
        if let path = Bundle.main.path(forResource: inspireFaceArchiveName, ofType: nil),
           isValidInspireFaceArchive(at: path) {
            return path
        }

        guard let resourceURL = Bundle.main.resourceURL else { return nil }
        let fallback = resourceURL.appendingPathComponent(inspireFaceArchiveName, isDirectory: false).path
        guard isValidInspireFaceArchive(at: fallback) else { return nil }
        return fallback
    }

    static var isInspireFaceBundled: Bool {
        inspireFaceResourcePath() != nil
    }

    static var inspireFaceBundleIssue: String? {
        guard let resourceURL = Bundle.main.resourceURL else { return nil }
        let legacyFolder = resourceURL
            .appendingPathComponent(inspireFaceArchiveName, isDirectory: true)
            .path
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: legacyFolder, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return "InspireFace 资源被解压成文件夹；请运行 scripts/setup_inspireface.sh 重新打入 tar 包。"
        }
        return nil
    }

    private static func isValidInspireFaceArchive(at path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return false
        }

        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber,
              size.intValue > 1_000_000 else {
            return false
        }

        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 512), header.count >= 262 else {
            return false
        }
        return header[257..<262] == Data("ustar".utf8)
    }
}
