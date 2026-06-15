import Foundation

/// 分析缓存统一门面：manifest 索引 + blob 路径 + 失效校验。
enum MediaAnalysisStore {
    private static let manifest = MediaAnalysisManifestDatabase.shared

    static func reconcile(items: [MediaItem]) {
        let validIDs = Set(items.map(\.id))
        manifest.prune(validIDs: validIDs)

        for item in items {
            let fingerprint = MediaFingerprint.from(item)
            for kind in AnalyzerKind.allCases {
                guard let row = manifest.row(mediaItemID: item.id, kind: kind) else { continue }
                if row.fingerprint != fingerprint || !isPreferencesValid(kind: kind, hash: row.preferencesHash) {
                    removeBlob(for: item.id, kind: kind, relativePath: row.blobPath)
                    manifest.remove(mediaItemID: item.id, kind: kind)
                }
            }
        }
    }

    static func remove(mediaItemID: String) {
        for kind in AnalyzerKind.allCases {
            if let row = manifest.row(mediaItemID: mediaItemID, kind: kind) {
                removeBlob(for: mediaItemID, kind: kind, relativePath: row.blobPath)
            }
        }
        manifest.remove(mediaItemID: mediaItemID)
        let legacy = legacyAudioURL(for: mediaItemID)
        if FileManager.default.fileExists(atPath: legacy.path) {
            try? FileManager.default.removeItem(at: legacy)
        }
    }

    static func registerBlob(
        mediaItemID: String,
        item: MediaItem?,
        kind: AnalyzerKind,
        relativeBlobPath: String,
        preferencesHash: String
    ) {
        let fingerprint = item.map(MediaFingerprint.from) ?? manifest.row(mediaItemID: mediaItemID, kind: kind)?.fingerprint
        guard let fingerprint else { return }

        let url = MediaAnalysisBlobPath.rootURL().appendingPathComponent(relativeBlobPath)
        let byteSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        manifest.upsert(
            MediaAnalysisManifestRow(
                mediaItemID: mediaItemID,
                analyzerKind: kind,
                fingerprint: fingerprint,
                schemaVersion: kind.schemaVersion,
                preferencesHash: preferencesHash,
                blobPath: relativeBlobPath,
                byteSize: byteSize,
                lastAccess: Date()
            )
        )
    }

    static func isBlobValid(mediaItemID: String, item: MediaItem, kind: AnalyzerKind, preferencesHash: String) -> Bool {
        guard let row = manifest.row(mediaItemID: mediaItemID, kind: kind) else { return false }
        return row.fingerprint == MediaFingerprint.from(item)
            && row.schemaVersion == kind.schemaVersion
            && row.preferencesHash == preferencesHash
    }

    static func byteSizeByKind() -> [AnalyzerKind: Int64] {
        manifest.byteSizeByKind()
    }

    static func totalByteSize() -> Int64 {
        byteSizeByKind().values.reduce(0, +)
    }

    static func clear(kind: AnalyzerKind?) {
        manifest.clear(kind: kind)
        if kind == .audio || kind == nil {
            let legacyDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("audio_analysis", isDirectory: true)
            try? FileManager.default.removeItem(at: legacyDir)
            try? FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        }
        if kind == .vision || kind == nil {
            let keyframes = MediaAnalysisBlobPath.rootURL().appendingPathComponent("keyframes", isDirectory: true)
            try? FileManager.default.removeItem(at: keyframes)
            try? FileManager.default.createDirectory(at: keyframes, withIntermediateDirectories: true)
        }
    }

    static func relativePath(for url: URL) -> String {
        let root = MediaAnalysisBlobPath.rootURL().path
        var path = url.path
        if path.hasPrefix(root + "/") {
            path.removeFirst(root.count + 1)
        }
        return path
    }

    private static func isPreferencesValid(kind: AnalyzerKind, hash: String) -> Bool {
        preferencesHash(for: kind) == hash
    }

    static func preferencesHash(for kind: AnalyzerKind) -> String {
        switch kind {
        case .audio:
            return AudioAnalysisPreferences.analysisCacheHash
        case .safety:
            return ContentSafetyPreferences.analysisCacheHash
        case .segments:
            return HighlightExcerptPreferences.segmentCacheHash
        case .vision, .feature:
            return VisionAnalysisPreferences.analysisCacheHash
        }
    }

    private static func removeBlob(for mediaItemID: String, kind: AnalyzerKind, relativePath: String) {
        let url = MediaAnalysisBlobPath.rootURL().appendingPathComponent(relativePath)
        try? FileManager.default.removeItem(at: url)
        if kind == .audio {
            let legacy = legacyAudioURL(for: mediaItemID)
            try? FileManager.default.removeItem(at: legacy)
        }
    }

    private static func legacyAudioURL(for mediaItemID: String) -> URL {
        MediaAnalysisBlobPath.legacyAudioFileURL(mediaItemID: mediaItemID)
    }
}

extension AudioAnalysisPreferences {
    static var analysisCacheHash: String {
        "v1"
    }
}

extension ContentSafetyPreferences {
    static var analysisCacheHash: String {
        var parts = [
            String(detectionConfidence),
            String(samplingInterval),
            nudeNetEnabled ? "1" : "0",
        ]
        for label in NudeNetClassLabels.ordered {
            parts.append(isNudeNetClassEnabled(label) ? "1" : "0")
        }
        return parts.joined(separator: "|")
    }
}

extension HighlightExcerptPreferences {
    static var segmentCacheHash: String {
        [
            selectionStrategy.rawValue,
            String(excerptDuration),
            multiSegmentEnabled ? "1" : "0",
            String(maxCandidates),
            String(minGap),
            String(minScoreRatio),
            exhaustPolicy.rawValue,
        ].joined(separator: "|")
    }
}
