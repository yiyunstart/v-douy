import Combine
import Foundation

/// 轻量变更广播，替代 App 内 NotificationCenter（iOS 16 兼容）。
/// 始终异步投递，避免 subscriber 在 `storeDidChange` 里再 `sync` 回 ingest 队列造成死锁。
final class ChangePublisher {
    private let subject = PassthroughSubject<Void, Never>()

    var publisher: AnyPublisher<Void, Never> {
        subject.eraseToAnyPublisher()
    }

    func send() {
        DispatchQueue.main.async { [weak self] in
            self?.subject.send(())
        }
    }
}
