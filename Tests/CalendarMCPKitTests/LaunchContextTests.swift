#if os(macOS)
import CalendarStore
import Testing
@testable import CalendarMCPKit

@Suite struct LaunchContextTests {
    @Test func appsRemoteServerNeverReadsEventKitItself() {
        // It inherits the app's permission, so access alone would pick EventKit in its process (issue #6).
        #expect(!LaunchContext.usesOwnEventKit(access: .granted, startedByApp: true))
        #expect(!LaunchContext.usesOwnEventKit(access: .notDetermined, startedByApp: true))
    }

    @Test func otherServersReadEventKitOnlyWithAccessOfTheirOwn() {
        #expect(LaunchContext.usesOwnEventKit(access: .granted, startedByApp: false))
        #expect(!LaunchContext.usesOwnEventKit(access: .notDetermined, startedByApp: false))
        #expect(!LaunchContext.usesOwnEventKit(access: .denied, startedByApp: false))
    }
}
#endif
