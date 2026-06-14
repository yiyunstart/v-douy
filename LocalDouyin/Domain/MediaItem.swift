import Foundation

enum MediaSource: String, Codable, CaseIterable {
    case photoLibrary
    case fileSystem
}

struct MediaItem: Identifiable, Hashable {
    let id: String
    let source: MediaSource
    /// 文件系统可直接使用；相册项需异步 resolve。
    let fileURL: URL?
    /// 播放文件系统视频前需重新开启的 Security-Scoped 目录。
    let accessScopeURL: URL?
    let duration: TimeInterval
    let creationDate: Date?
    let displayName: String?
    /// 相册索引尺寸或文件侧后续探测结果；播放方向以 `VideoAspectCache` 为准。
    let pixelWidth: Int?
    let pixelHeight: Int?

    init(
        id: String,
        source: MediaSource,
        fileURL: URL?,
        accessScopeURL: URL? = nil,
        duration: TimeInterval,
        creationDate: Date?,
        displayName: String?,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil
    ) {
        self.id = id
        self.source = source
        self.fileURL = fileURL
        self.accessScopeURL = accessScopeURL
        self.duration = duration
        self.creationDate = creationDate
        self.displayName = displayName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    var isPlayableLocally: Bool {
        switch source {
        case .fileSystem:
            return fileURL != nil
        case .photoLibrary:
            return true
        }
    }
}
