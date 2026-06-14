import AVFoundation
import Foundation

enum VideoMetadataProbe {
    private static let accessManager = BookmarkAccessManager.shared

    static func probe(for item: MediaItem) async -> VideoDisplayMetadata? {
        switch item.source {
        case .photoLibrary:
            if let width = item.pixelWidth, let height = item.pixelHeight {
                return VideoDisplayMetadata.fromPixelSize(width: width, height: height)
            }
            return nil
        case .fileSystem:
            guard let fileURL = item.fileURL else { return nil }
            return await probeFileURL(fileURL, accessScopeURL: item.accessScopeURL)
        }
    }

    static func probe(playerItem: AVPlayerItem) async -> VideoDisplayMetadata? {
        await probe(asset: playerItem.asset)
    }

    static func probe(asset: AVAsset) async -> VideoDisplayMetadata? {
        do {
            let tracks = try await asset.load(.tracks)
            guard let videoTrack = tracks.first(where: { $0.mediaType == .video }) else { return nil }
            let naturalSize = try await videoTrack.load(.naturalSize)
            let transform = try await videoTrack.load(.preferredTransform)
            let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
            return VideoDisplayMetadata.from(displaySize: rect.size)
        } catch {
            return nil
        }
    }

    static func storeEstimatedMetadata(for item: MediaItem) {
        guard VideoAspectCache.shared.needsProbe(for: item.id) else { return }
        guard let metadata = metadataEstimate(for: item) else { return }
        VideoAspectCache.shared.store(id: item.id, metadata: metadata, probed: false)
    }

    @discardableResult
    static func storeProbedMetadata(for item: MediaItem, playerItem: AVPlayerItem) async -> VideoDisplayMetadata? {
        guard VideoAspectCache.shared.needsProbe(for: item.id),
              let metadata = await probe(playerItem: playerItem) else {
            return nil
        }
        VideoAspectCache.shared.store(id: item.id, metadata: metadata, probed: true)
        return metadata
    }

    private static func metadataEstimate(for item: MediaItem) -> VideoDisplayMetadata? {
        if let width = item.pixelWidth, let height = item.pixelHeight {
            return VideoDisplayMetadata.fromPixelSize(width: width, height: height)
        }
        return nil
    }

    private static func probeFileURL(_ fileURL: URL, accessScopeURL: URL?) async -> VideoDisplayMetadata? {
        await withCheckedContinuation { continuation in
            let work = {
                let asset = AVURLAsset(url: fileURL)
                Task {
                    let metadata = await probe(asset: asset)
                    continuation.resume(returning: metadata)
                }
            }

            if let scopeURL = accessScopeURL {
                accessManager.withAccess(scopeURL, perform: work)
            } else {
                work()
            }
        }
    }
}
