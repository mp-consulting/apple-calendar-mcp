import CalendarFixtures
import CalendarStore
import Foundation
import MCP
import Testing

@testable import CalendarMCPKit

@Suite struct BlockingWorkTests {
    /// More calls waiting for the user than the shared pool has threads: other tasks still run.
    @available(macOS 15, *)
    @Test func callsWaitingForApprovalLeaveTheServerRunning() async throws {
        let backend = StandardFixture.backend(now: now)
        let event = try #require(try backend.events(in: day(23), day(24)).first { $0.title == "Dentist" })
        let answered = DispatchSemaphore(value: 0)
        let waiting = Waiting()
        let toolbox = CalendarToolbox(
            backend: { backend }, settings: SettingsProvider(url: FileManager.default.temporaryDirectory.appending(path: "acm-none-\(UUID()).json")),
            activity: nil, journal: nil,
            approver: { _, _ in
                waiting.add()
                _ = answered.wait(timeout: .now() + 10)  // so that a blocked pool fails the test instead of hanging it
                return .denied
            })
        toolbox.now = { now }
        let calls = ProcessInfo.processInfo.activeProcessorCount + 4
        let started = Date()
        let all = Task {
            await withTaskGroup(of: Bool?.self) { group in
                for _ in 0..<calls { group.addTask { await toolbox.call("delete_event", arguments: ["id": .string(event.ref.string)]).isError } }
                return await group.reduce(into: [Bool?]()) { $0.append($1) }
            }
        }
        while waiting.count < calls, Date().timeIntervalSince(started) < 9 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(waiting.count == calls)
        #expect(Date().timeIntervalSince(started) < 5)
        for _ in 0..<calls { answered.signal() }
        #expect(await all.value == Array(repeating: true, count: calls))
    }

    private final class Waiting: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }
}
