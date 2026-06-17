import Foundation

/// 安装包内人脸模型资源定位（Copy Bundle Resources）。
enum FaceModelBundle {
    static let arcFaceMBFModelName = "ArcFaceMBF"
    static let arcFaceR50ModelName = "ArcFaceR50"
    static let arcFaceR50MetaName = "arcface_r50_meta"
    /// InspireFace SDK 需要 **tar 资源包文件** 路径（如官方 `test_res/pack/Pikachu`），不是解压目录。
    static let inspireFaceArchiveName = "InspireFacePikachu"

    static func arcFaceR50ModelURL() -> URL? {
        modelURL(named: arcFaceR50ModelName)
    }

    static func arcFaceMBFModelURL() -> URL? {
        modelURL(named: arcFaceMBFModelName)
    }

    /// 兼容旧调用：优先 R50，其次 MBF。
    static func arcFaceModelURL() -> URL? {
        arcFaceR50ModelURL() ?? arcFaceMBFModelURL()
    }

    static var isArcFaceR50Bundled: Bool {
        arcFaceR50ModelURL() != nil
    }

    static var isArcFaceMBFBundled: Bool {
        arcFaceMBFModelURL() != nil
    }

    static var isArcFaceBundled: Bool {
        isArcFaceR50Bundled || isArcFaceMBFBundled
    }

    static func arcFaceR50MetaURL() -> URL? {
        Bundle.main.url(forResource: arcFaceR50MetaName, withExtension: "json")
    }

    private static func modelURL(named name: String) -> URL? {
        if let compiled = Bundle.main.url(forResource: name, withExtension: "mlmodelc") {
            return compiled
        }
        return Bundle.main.url(forResource: name, withExtension: "mlpackage")
    }

    static var arcFaceBundleSummary: String {
        switch (isArcFaceR50Bundled, isArcFaceMBFBundled) {
        case (true, true): return "R50 + MBF"
        case (true, false): return "R50"
        case (false, true): return "MBF"
        case (false, false): return "未安装"
        }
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

    static let scrfdModelName = "SCRFD500m"
    static let scrfdMetaName = "scrfd500m_meta"
    static let scrfdMean: Double = 127.5
    static let scrfdStd: Double = 128.0

    static func scrfdModelURL() -> URL? {
        if let compiled = Bundle.main.url(forResource: scrfdModelName, withExtension: "mlmodelc") {
            return compiled
        }
        return Bundle.main.url(forResource: scrfdModelName, withExtension: "mlpackage")
    }

    static func scrfdMetaURL() -> URL? {
        Bundle.main.url(forResource: scrfdMetaName, withExtension: "json")
    }

    static var isSCRFCBundled: Bool {
        scrfdModelURL() != nil
    }

    // MARK: - buffalo_l 实验套件

    static let scrfd10gModelName = "SCRFD10G"
    static let scrfd10gMetaName = "scrfd10g_meta"
    static let landmark106ModelName = "Landmark106"
    static let landmark106MetaName = "landmark106_meta"
    static let genderAgeModelName = "GenderAge"
    static let genderAgeMetaName = "genderage_meta"

    static func scrfd10gModelURL() -> URL? {
        modelURL(named: scrfd10gModelName)
    }

    static func scrfd10gMetaURL() -> URL? {
        Bundle.main.url(forResource: scrfd10gMetaName, withExtension: "json")
    }

    static var isSCRFD10GBundled: Bool {
        scrfd10gModelURL() != nil
    }

    static func landmark106ModelURL() -> URL? {
        modelURL(named: landmark106ModelName)
    }

    static func landmark106MetaURL() -> URL? {
        Bundle.main.url(forResource: landmark106MetaName, withExtension: "json")
    }

    static var isLandmark106Bundled: Bool {
        landmark106ModelURL() != nil
    }

    static func genderAgeModelURL() -> URL? {
        modelURL(named: genderAgeModelName)
    }

    static func genderAgeMetaURL() -> URL? {
        Bundle.main.url(forResource: genderAgeMetaName, withExtension: "json")
    }

    static var isGenderAgeBundled: Bool {
        genderAgeModelURL() != nil
    }

    static var isBuffaloLExperimentalBundled: Bool {
        isSCRFD10GBundled && isLandmark106Bundled && isGenderAgeBundled
    }

    static var buffaloLExperimentalBundleSummary: String {
        var parts: [String] = []
        if isSCRFD10GBundled { parts.append("det_10g") }
        if isLandmark106Bundled { parts.append("106pt") }
        if isGenderAgeBundled { parts.append("genderage") }
        if isArcFaceR50Bundled { parts.append("R50") }
        return parts.isEmpty ? "未安装" : parts.joined(separator: " · ")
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
