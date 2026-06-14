import UIKit

/// iOS 禁止在后台提交 Metal；播放视频时推迟 LLM，避免与解码抢 GPU/CPU。
@MainActor
final class LLMRuntimeGate {
    static let shared = LLMRuntimeGate()

    private(set) var isForeground = true
    private(set) var isPlaybackActive = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private init() {}

    func startMonitoring() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(appWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        isForeground = UIApplication.shared.applicationState == .active
    }

    var allowsGPUWork: Bool {
        isForeground && UIApplication.shared.applicationState == .active
    }

    var allowsInference: Bool {
        allowsGPUWork && !isPlaybackActive
    }

    func setPlaybackActive(_ active: Bool) {
        guard isPlaybackActive != active else { return }
        isPlaybackActive = active
        if allowsInference {
            resumeWaiters()
            resumeWorkIfNeeded()
        }
    }

    func waitUntilActive() async {
        if allowsGPUWork { return }
        await waitForResume()
    }

    func waitUntilInferenceAllowed() async {
        if allowsInference { return }
        await waitForResume()
    }

    func resumeWorkIfNeeded() {
        Task(priority: .utility) {
            await LLMGenerationCoordinator.shared.resumeWhenIdle()
        }
    }

    private func waitForResume() async {
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func resumeWaiters() {
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }

    @objc private func appDidBecomeActive() {
        isForeground = true
        resumeWaiters()
        resumeWorkIfNeeded()
    }

    @objc private func appWillResignActive() {
        isForeground = false
    }
}
