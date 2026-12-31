#if os(macOS)
import Combine
import Foundation

/// Prevent concurrent copy/move/rename/trash operations even across windows.
/// Publish affected directories after success or partial failure so other panes
/// cannot keep displaying obsolete file names.
@MainActor
final class FileMutationCoordinator {
    static let shared = FileMutationCoordinator()

    let changes = PassthroughSubject<Set<URL>, Never>()
    private var running = false

    private init() {}

    func begin() -> Bool {
        guard !running else { return false }
        running = true
        return true
    }

    func finish(affectedFolders: Set<URL>) {
        running = false
        changes.send(affectedFolders)
    }
}

/// Link cancellation of the UI task to its detached worker. Directory enumeration
/// checks for cancellation periodically; mutations intentionally run to completion.
enum BackgroundWork {
    static func run<Value: Sendable>(
        priority: TaskPriority = .userInitiated,
        _ operation: @escaping @Sendable () -> Value
    ) async -> Value {
        let worker = Task.detached(priority: priority) { operation() }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
#endif
