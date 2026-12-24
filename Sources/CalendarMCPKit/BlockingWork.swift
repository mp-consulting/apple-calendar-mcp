import Dispatch

/// Runs work that blocks its thread (EventKit, a request to the menu bar app, waiting for an approval) away from
/// Swift's shared thread pool. That pool has about one thread per core: a few calls waiting for a busy app would leave
/// none for the rest of the server, its HTTP requests and sign-in pages included.
enum BlockingWork {
    static func run<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
        if #available(macOS 15, *) {
            return try await withTaskExecutorPreference(BlockingExecutor.shared) { try await work() }
        }
        // macOS 14 cannot choose the threads a task runs on.
        return try await work()
    }
}

/// Dispatch adds threads (64 at most) while others are blocked.
@available(macOS 15, *)
private final class BlockingExecutor: TaskExecutor {
    static let shared = BlockingExecutor()
    private let queue = DispatchQueue(label: "apple-calendar-mcp.blocking", qos: .userInitiated, attributes: .concurrent)

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let executor = asUnownedTaskExecutor()
        queue.async { job.runSynchronously(on: executor) }
    }
}
