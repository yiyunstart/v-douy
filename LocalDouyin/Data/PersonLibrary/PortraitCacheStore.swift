import CoreGraphics
import Foundation
import UIKit

/// 阶段一：按视频 + 脸槽缓存展示用头像裁切（与 embedding 解耦，支持多脸）。
enum PortraitCacheStore {
    struct FaceSlot: Codable, Hashable, Sendable, Identifiable {
        let slotID: UUID
        let portraitPath: String
        let timestamp: TimeInterval
        let qualityScore: Float
        let portraitPixelSize: Int
        let faceBoundingBox: NormalizedRect
        let isDraft: Bool
        /// 为 false 表示无脸中心帧占位，阶段二 Re-ID 应跳过。
        let eligibleForRecognition: Bool
        let updatedAt: Date

        var id: UUID { slotID }

        init(
            slotID: UUID,
            portraitPath: String,
            timestamp: TimeInterval,
            qualityScore: Float,
            portraitPixelSize: Int,
            faceBoundingBox: NormalizedRect,
            isDraft: Bool,
            eligibleForRecognition: Bool = true,
            updatedAt: Date
        ) {
            self.slotID = slotID
            self.portraitPath = portraitPath
            self.timestamp = timestamp
            self.qualityScore = qualityScore
            self.portraitPixelSize = portraitPixelSize
            self.faceBoundingBox = faceBoundingBox
            self.isDraft = isDraft
            self.eligibleForRecognition = eligibleForRecognition
            self.updatedAt = updatedAt
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            slotID = try container.decode(UUID.self, forKey: .slotID)
            portraitPath = try container.decode(String.self, forKey: .portraitPath)
            timestamp = try container.decode(TimeInterval.self, forKey: .timestamp)
            qualityScore = try container.decode(Float.self, forKey: .qualityScore)
            portraitPixelSize = try container.decode(Int.self, forKey: .portraitPixelSize)
            faceBoundingBox = try container.decode(NormalizedRect.self, forKey: .faceBoundingBox)
            isDraft = try container.decode(Bool.self, forKey: .isDraft)
            eligibleForRecognition = try container.decodeIfPresent(Bool.self, forKey: .eligibleForRecognition) ?? true
            updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        }
    }

    struct Manifest: Codable, Sendable {
        let mediaItemID: String
        var faces: [FaceSlot]
        let updatedAt: Date
    }

    private struct LegacyManifest: Codable {
        let mediaItemID: String
        let timestamp: TimeInterval
        let qualityScore: Float
        let portraitPath: String
        let portraitPixelSize: Int
        let faceBoundingBox: NormalizedRect
        let updatedAt: Date
    }

    static var rootURL: URL {
        PersonLibraryStorage.portraitCacheRootURL
    }

    static func mediaDirectory(for mediaItemID: String) -> URL {
        rootURL.appendingPathComponent(mediaItemID, isDirectory: true)
    }

    static func manifestURL(for mediaItemID: String) -> URL {
        mediaDirectory(for: mediaItemID).appendingPathComponent("manifest.json")
    }

    static func portraitURL(for mediaItemID: String, slotID: UUID) -> URL {
        mediaDirectory(for: mediaItemID).appendingPathComponent("\(slotID.uuidString).jpg")
    }

    /// 兼容旧版单文件 `best.jpg`。
    static func legacyPortraitURL(for mediaItemID: String) -> URL {
        mediaDirectory(for: mediaItemID).appendingPathComponent("best.jpg")
    }

    /// 写入或升级单槽；首次写入 / 质量更高 / 仍为 draft 时返回 true。
    @discardableResult
    static func saveOrUpgradeSlot(
        mediaItemID: String,
        slotID: UUID,
        jpegData: Data,
        timestamp: TimeInterval,
        qualityScore: Float,
        portraitPixelSize: Int,
        faceBoundingBox: NormalizedRect,
        asDraft: Bool,
        eligibleForRecognition: Bool = true
    ) throws -> Bool {
        let directory = mediaDirectory(for: mediaItemID)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var manifest = loadManifest(for: mediaItemID)
            ?? Manifest(mediaItemID: mediaItemID, faces: [], updatedAt: Date())

        let portraitPath = portraitURL(for: mediaItemID, slotID: slotID)
        if let index = manifest.faces.firstIndex(where: { $0.slotID == slotID }) {
            let existing = manifest.faces[index]
            let shouldReplace =
                asDraft && existing.isDraft
                || qualityScore > existing.qualityScore
                || !FileManager.default.fileExists(atPath: existing.portraitPath)
            guard shouldReplace else { return false }
        }

        try jpegData.write(to: portraitPath, options: .atomic)
        let slot = FaceSlot(
            slotID: slotID,
            portraitPath: portraitPath.path,
            timestamp: timestamp,
            qualityScore: qualityScore,
            portraitPixelSize: portraitPixelSize,
            faceBoundingBox: faceBoundingBox,
            isDraft: asDraft,
            eligibleForRecognition: eligibleForRecognition,
            updatedAt: Date()
        )

        if let index = manifest.faces.firstIndex(where: { $0.slotID == slotID }) {
            manifest.faces[index] = slot
        } else {
            manifest.faces.append(slot)
        }
        manifest = Manifest(
            mediaItemID: mediaItemID,
            faces: manifest.faces.sorted { $0.qualityScore > $1.qualityScore },
            updatedAt: Date()
        )
        try writeManifest(manifest)
        return true
    }

    /// 会话结束：将 draft 标记为最终版本（质量已是在线选出的最佳）。
    static func finalizeDrafts(for mediaItemID: String) throws {
        guard var manifest = loadManifest(for: mediaItemID) else { return }
        guard manifest.faces.contains(where: \.isDraft) else { return }
        manifest = Manifest(
            mediaItemID: mediaItemID,
            faces: manifest.faces.map {
                FaceSlot(
                    slotID: $0.slotID,
                    portraitPath: $0.portraitPath,
                    timestamp: $0.timestamp,
                    qualityScore: $0.qualityScore,
                    portraitPixelSize: $0.portraitPixelSize,
                    faceBoundingBox: $0.faceBoundingBox,
                    isDraft: false,
                    eligibleForRecognition: $0.eligibleForRecognition,
                    updatedAt: Date()
                )
            },
            updatedAt: Date()
        )
        try writeManifest(manifest)
    }

    @available(*, deprecated, message: "Use saveOrUpgradeSlot")
    @discardableResult
    static func save(
        mediaItemID: String,
        jpegData: Data,
        timestamp: TimeInterval,
        qualityScore: Float,
        portraitPixelSize: Int,
        faceBoundingBox: NormalizedRect
    ) throws -> Manifest {
        let slotID = UUID()
        _ = try saveOrUpgradeSlot(
            mediaItemID: mediaItemID,
            slotID: slotID,
            jpegData: jpegData,
            timestamp: timestamp,
            qualityScore: qualityScore,
            portraitPixelSize: portraitPixelSize,
            faceBoundingBox: faceBoundingBox,
            asDraft: false
        )
        return loadManifest(for: mediaItemID)!
    }

    static func loadManifest(for mediaItemID: String) -> Manifest? {
        let url = manifestURL(for: mediaItemID)
        guard let data = try? Data(contentsOf: url) else {
            return loadLegacyManifest(for: mediaItemID)
        }

        if let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
           !manifest.faces.isEmpty {
            let valid = manifest.faces.filter {
                FileManager.default.fileExists(atPath: $0.portraitPath)
            }
            guard !valid.isEmpty else { return loadLegacyManifest(for: mediaItemID) }
            return Manifest(
                mediaItemID: manifest.mediaItemID,
                faces: valid,
                updatedAt: manifest.updatedAt
            )
        }

        if let legacy = try? JSONDecoder().decode(LegacyManifest.self, from: data),
           FileManager.default.fileExists(atPath: legacy.portraitPath) {
            return migrateLegacyManifest(legacy)
        }

        return loadLegacyManifest(for: mediaItemID)
    }

    static func loadFaceSlots(for mediaItemID: String) -> [FaceSlot] {
        loadManifest(for: mediaItemID)?.faces ?? []
    }

    static func recognitionEligibleFaceSlots(for mediaItemID: String) -> [FaceSlot] {
        loadFaceSlots(for: mediaItemID).filter(\.eligibleForRecognition)
    }

    @discardableResult
    static func removeSlot(for mediaItemID: String, slotID: UUID) -> Bool {
        guard var manifest = loadManifest(for: mediaItemID) else { return false }
        guard let index = manifest.faces.firstIndex(where: { $0.slotID == slotID }) else { return false }
        let removed = manifest.faces.remove(at: index)
        try? FileManager.default.removeItem(atPath: removed.portraitPath)
        if manifest.faces.isEmpty {
            delete(for: mediaItemID)
        } else {
            manifest = Manifest(
                mediaItemID: mediaItemID,
                faces: manifest.faces,
                updatedAt: Date()
            )
            try? writeManifest(manifest)
        }
        return true
    }

    static func loadCGImage(for mediaItemID: String, slotID: UUID? = nil) -> CGImage? {
        guard let manifest = loadManifest(for: mediaItemID) else { return nil }
        let slot: FaceSlot?
        if let slotID {
            slot = manifest.faces.first { $0.slotID == slotID }
        } else {
            slot = manifest.faces.max(by: { $0.qualityScore < $1.qualityScore })
        }
        guard let slot,
              let image = UIImage(contentsOfFile: slot.portraitPath)?.cgImage else {
            return nil
        }
        return image
    }

    static func delete(for mediaItemID: String) {
        let directory = mediaDirectory(for: mediaItemID)
        try? FileManager.default.removeItem(at: directory)
    }

    static func deleteAll() {
        try? FileManager.default.removeItem(at: rootURL)
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    private static func writeManifest(_ manifest: Manifest) throws {
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: manifestURL(for: manifest.mediaItemID), options: .atomic)
    }

    private static func loadLegacyManifest(for mediaItemID: String) -> Manifest? {
        let legacyPath = legacyPortraitURL(for: mediaItemID)
        guard FileManager.default.fileExists(atPath: legacyPath.path) else { return nil }
        return Manifest(
            mediaItemID: mediaItemID,
            faces: [
                FaceSlot(
                    slotID: PersonLibraryStore.legacyPortraitSlotID(for: mediaItemID),
                    portraitPath: legacyPath.path,
                    timestamp: 0,
                    qualityScore: 0,
                    portraitPixelSize: 0,
                    faceBoundingBox: NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                    isDraft: false,
                    updatedAt: Date()
                ),
            ],
            updatedAt: Date()
        )
    }

    private static func migrateLegacyManifest(_ legacy: LegacyManifest) -> Manifest {
        Manifest(
            mediaItemID: legacy.mediaItemID,
            faces: [
                FaceSlot(
                    slotID: UUID(),
                    portraitPath: legacy.portraitPath,
                    timestamp: legacy.timestamp,
                    qualityScore: legacy.qualityScore,
                    portraitPixelSize: legacy.portraitPixelSize,
                    faceBoundingBox: legacy.faceBoundingBox,
                    isDraft: false,
                    updatedAt: legacy.updatedAt
                ),
            ],
            updatedAt: legacy.updatedAt
        )
    }
}
