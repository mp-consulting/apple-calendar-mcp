#if os(macOS)
import AppKit
import CalendarStore
import Foundation

/// How a server reaches the calendar: EventKit right here when this process may read calendars (a terminal that has
/// Calendars access), else EventKit in the menu bar app over the bridge, which the server opens when needed. The
/// remote server the app runs always uses the bridge.
public enum LaunchContext {
    public static let appBundleID = "com.mpconsulting.AppleCalendarMCP"

    /// Set by the app in the environment of the remote server it runs.
    public static let remoteChildKey = "APPLE_CALENDAR_MCP_REMOTE_CHILD"

    /// Whether the menu bar app started this process (its remote server).
    public static var isStartedByApp: Bool { ProcessInfo.processInfo.environment[remoteChildKey] != nil }

    /// Whether a server reads EventKit in its own process. Not the app's remote server: it counts as having the app's
    /// permission, but its EventKit can stay empty until the process restarts, even with a new store (issue #6). The
    /// app's own store is the one that follows the permission.
    static func usesOwnEventKit(access: AccessState, startedByApp: Bool) -> Bool {
        access == .granted && !startedByApp
    }

    /// The backend for a server process. Throws when there is none (an unsigned build cannot use the bridge); the
    /// toolbox reports that on each call and tries again on the next.
    public static func backend(socket: URL = SharedPaths.bridgeSocket) throws -> any CalendarBackend {
        if usesOwnEventKit(access: EventKitBackend.authorization(), startedByApp: isStartedByApp) { return EventKitBackend() }
        if isStartedByApp {
            // Ends with the app: a request that comes in while the app quits must not open it again.
            return BridgeBackend(client: BridgeClient(socket: socket, requirement: try PeerRequirement.matchingSelf(), launcher: nil))
        }
        return BridgeBackend(client: try bridgeClient(socket: socket))
    }

    /// A client for the app's bridge that opens the app when it is not running.
    public static func bridgeClient(socket: URL = SharedPaths.bridgeSocket) throws -> BridgeClient {
        BridgeClient(socket: socket, requirement: try PeerRequirement.matchingSelf(), launcher: { try openApp() })
    }

    /// Asks the user through the app (which is opened if needed).
    public static func approver(socket: URL = SharedPaths.bridgeSocket) -> Approver {
        { request, timeout in try bridgeClient(socket: socket).requestApproval(request, timeout: timeout) }
    }

    /// The menu bar app: the one this server sits in, else the one Launch Services knows.
    public static func appURL() -> URL? {
        var url = URL(filePath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        while url.path != "/" {
            url.deleteLastPathComponent()
            if url.pathExtension == "app", Bundle(url: url)?.bundleIdentifier == appBundleID { return url }
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: appBundleID)
    }

    /// Opens the menu bar app in the background (it shows no window on launch).
    static func openApp() throws {
        guard let url = appURL() else {
            throw CalendarError(
                "The Apple Calendar MCP app is not installed. It holds the Calendars permission: install it from "
                    + "https://github.com/mp-consulting/apple-calendar-mcp/releases and open it once.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
    }
}
#endif
