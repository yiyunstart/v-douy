import Combine
import Foundation

extension Notification.Name {
    static let personFeedFilterDidActivate = Notification.Name("personFeedFilterDidActivate")
}

/// 按人员筛选 Feed 播放列表（P1）。
@MainActor
final class PersonFeedFilter: ObservableObject {
    static let shared = PersonFeedFilter()

    @Published private(set) var personID: UUID?
    @Published private(set) var personName: String?

    /// 应用筛选后首次刷新 Feed 时定位到此视频（由 Feed 消费后清空）。
    private(set) var pendingStartMediaItemID: String?
    /// 定位后可选 seek 到该人员在此视频中的出镜时刻。
    private(set) var pendingSeekTimestamp: TimeInterval?

    var filterDidChange: AnyPublisher<Void, Never> {
        $personID.dropFirst().map { _ in () }.eraseToAnyPublisher()
    }

    private init() {}

    func apply(
        personID: UUID,
        personName: String,
        startAt mediaItemID: String? = nil,
        seekTo timestamp: TimeInterval? = nil
    ) {
        self.personID = personID
        self.personName = personName
        pendingStartMediaItemID = mediaItemID
        pendingSeekTimestamp = timestamp
        NotificationCenter.default.post(name: .personFeedFilterDidActivate, object: nil)
    }

    func clear() {
        guard personID != nil else { return }
        personID = nil
        personName = nil
        pendingStartMediaItemID = nil
        pendingSeekTimestamp = nil
    }

    /// 取出并清空待播放定位（仅消费一次）。
    func consumePendingPlaybackFocus() -> (mediaItemID: String?, seekTimestamp: TimeInterval?) {
        defer {
            pendingStartMediaItemID = nil
            pendingSeekTimestamp = nil
        }
        return (pendingStartMediaItemID, pendingSeekTimestamp)
    }

    var isActive: Bool {
        personID != nil
    }
}
