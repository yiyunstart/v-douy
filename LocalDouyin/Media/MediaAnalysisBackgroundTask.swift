import BackgroundTasks
import Foundation

enum MediaAnalysisBackgroundTask {
    static let identifier = "com.qitengfei.LocalDouyin.media-analysis-prewarm"
    private static var hasPendingRequest = false

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(processingTask)
        }
    }

    static func scheduleIfNeeded() {
        guard PlaybackCachePreferences.backgroundAnalysisEnabled else { return }
        guard !hasPendingRequest else { return }

        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = true
        do {
            try BGTaskScheduler.shared.submit(request)
            hasPendingRequest = true
        } catch {
            // 后台任务提交失败时忽略，前台调度仍可用。
        }
    }

    private static func handle(_ task: BGProcessingTask) {
        hasPendingRequest = false
        let work = Task {
            let items = await MainActor.run { ContentCatalog.shared.playlist.items }
            await MainActor.run {
                MediaAnalysisScheduler.shared.scheduleBackground(items: items, limit: 20)
            }
            try? await Task.sleep(for: .seconds(30))
            task.setTaskCompleted(success: !Task.isCancelled)
            scheduleIfNeeded()
        }
        task.expirationHandler = { work.cancel() }
    }
}
