import BackgroundTasks
import Foundation

enum PersonLibraryBackgroundTask {
    static let identifier = "com.qitengfei.LocalDouyin.person-library-index"
    private static var hasPendingRequest = false

    static func register(engine: PersonLibraryEngine) {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier,
            using: nil
        ) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(processingTask, engine: engine)
        }
    }

    static func scheduleIfNeeded() {
        guard PersonLibraryPreferences.isEnabled,
              PersonLibraryPreferences.backgroundIndexingEnabled else { return }
        guard !hasPendingRequest else { return }

        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = true
        do {
            try BGTaskScheduler.shared.submit(request)
            hasPendingRequest = true
        } catch {
            PersonLibraryLog.logger.error("BGProcessingTask submit failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func handle(_ task: BGProcessingTask, engine: PersonLibraryEngine) {
        hasPendingRequest = false
        let work = Task {
            await engine.runBackgroundProcessingTask()
            if !Task.isCancelled {
                task.setTaskCompleted(success: true)
                scheduleIfNeeded()
            } else {
                task.setTaskCompleted(success: false)
            }
        }

        task.expirationHandler = {
            work.cancel()
        }
    }
}
