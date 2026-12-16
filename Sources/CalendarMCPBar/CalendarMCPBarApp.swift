import AppKit
import MPMenuBarKit
import CalendarStore
import SwiftUI

/// Menu bar agent: holds the Calendars permission for the MCP servers, asks before deletions and changes that other
/// people see, and sets up Claude.
@main
struct CalendarMCPBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Hidden while another MP Consulting app shows the shared icon (see `MenuBarGroup`).
        MenuBarExtra(isInserted: Binding(get: { !delegate.group.hidesOwnIcon }, set: { _ in })) {
            MenuContent(model: delegate.model)
        } label: {
            MenuBarLabel(model: delegate.model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: delegate.model)
        }
    }
}

struct MenuBarLabel: View {
    @Bindable var model: AgentModel

    var body: some View {
        let symbol = !model.pending.isEmpty ? "calendar.badge.exclamationmark" : (model.attention.isEmpty ? "calendar" : "calendar.badge.clock")
        if model.settings.showNextEventInMenuBar, let next = model.nextEvent, next.start.timeIntervalSince(model.clock()) < 12 * 3600 {
            Label("\(next.start.formatted(.dateTime.hour().minute())) \(String(next.title.prefix(22)))", systemImage: symbol)
                .labelStyle(.titleAndIcon)
        } else {
            Image(systemName: symbol)
        }
    }
}

/// Starts the background work at launch (not when the menu first opens) and owns the AppKit windows that must
/// appear on their own: the floating approval panel and the preview windows.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AgentModel(demo: CommandLine.arguments.contains("--demo"))
    /// The shared menu bar icon of the MP Consulting apps; this app's panel opens under it while grouped.
    lazy var group = MenuBarGroup(member: MenuBarMember(
        id: Bundle.main.bundleIdentifier ?? "com.mpconsulting.AppleCalendarMCP",
        name: "Apple Calendar MCP", symbol: "calendar", order: 20
    )) { [weak self] anchor in
        guard let self else { return }
        groupPanel.show(MenuContent(model: model), below: anchor)
    }
    private let groupPanel = MenuBarPanel()
    private var approvalPanel: NSPanel?
    private var previewWindows: [NSWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        model.openApprovalWindow = { [weak self] in self?.showApprovals() }
        model.closeApprovalWindow = { [weak self] in self?.approvalPanel?.orderOut(nil) }
        model.start()
        model.menuBarGroup = group
        group.start()
        syncGroup()
        if model.demo, let index = CommandLine.arguments.firstIndex(of: "--approval"), index + 1 < CommandLine.arguments.count,
            let count = Int(CommandLine.arguments[index + 1])
        {
            model.loadDemoApprovals(count)
        }
        if CommandLine.arguments.contains("--preview") { showPreview() }
        if let index = CommandLine.arguments.firstIndex(of: "--snapshot"), index + 1 < CommandLine.arguments.count {
            let folder = URL(filePath: CommandLine.arguments[index + 1])
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                Snapshots.render(model: model, to: folder)
                NSApp.terminate(nil)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stopBridge()
    }

    /// Keeps this app's badge and what needs attention current in the shared menu.
    private func syncGroup() {
        withObservationTracking {
            let attention = model.attention
            group.update(
                badge: model.pending.count,
                problem: attention.count > 1 ? "\(attention.count) things need attention" : attention.first?.title)
        } onChange: {
            Task { @MainActor [weak self] in self?.syncGroup() }
        }
    }

    /// A floating panel above other windows, so a request is never missed.
    func showApprovals() {
        if approvalPanel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            panel.title = "Apple Calendar MCP"
            panel.titlebarAppearsTransparent = true
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.isReleasedWhenClosed = false
            panel.contentViewController = NSHostingController(rootView: ApprovalWindow(model: model))
            approvalPanel = panel
        }
        approvalPanel?.center()
        approvalPanel?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// `--preview`: the panel's three tabs as ordinary windows (for design work).
    private func showPreview() {
        func window(_ title: String, _ view: some View, at origin: NSPoint) {
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = title
            window.setFrameOrigin(origin)
            window.makeKeyAndOrderFront(nil)
            previewWindows.append(window)
        }
        window("Apple Calendar MCP — Calendar", MenuContent(model: model, fixedTab: .calendar), at: NSPoint(x: 60, y: 120))
        window("Apple Calendar MCP — Claude", MenuContent(model: model, fixedTab: .claude), at: NSPoint(x: 480, y: 120))
        window("Apple Calendar MCP — Settings", MenuContent(model: model, fixedTab: .settings), at: NSPoint(x: 900, y: 120))
        NSApp.activate()
    }
}

/// `--snapshot DIR`: renders each tab and the approval window to PNG without a screen (for the README).
@MainActor
enum Snapshots {
    static func render(model: AgentModel, to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var windows: [NSWindow] = []
        // Dark images keep the plain names; light ones get a "-light" suffix (the README picks per reader).
        for (appearanceName, suffix) in [(NSAppearance.Name.darkAqua, ""), (.aqua, "-light")] {
            NSApp.appearance = NSAppearance(named: appearanceName)
            func save(_ view: some View, _ name: String) {
                // AppKit draws the hosted view into a bitmap: real controls and scroll views, no screen needed.
                let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
                host.appearance = NSAppearance(named: appearanceName)
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: appearanceName)
                window.contentView = host
                window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
                window.orderFrontRegardless()
                windows.append(window)
                host.layoutSubtreeIfNeeded()
                host.display()
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                if let png = bitmap.representation(using: .png, properties: [:]) {
                    try? png.write(to: folder.appending(path: "\(name)\(suffix).png"))
                }
            }
            save(MenuContent(model: model, fixedTab: .calendar), "tab-calendar")
            save(MenuContent(model: model, fixedTab: .claude), "tab-claude")
            save(MenuContent(model: model, fixedTab: .settings), "tab-settings")
            save(ApprovalWindow(model: model), "approval")
            if model.settings.remoteAccess {
                save(Form { RemoteSection(model: model) }.formStyle(.grouped).frame(width: 520), "settings-remote")
                let connect = ApprovalRequest(
                    tool: "connect", client: "Claude", kind: .connect, title: "Claude wants to connect to Apple Calendar",
                    items: ["Read and change your calendars and reminders", "Deletions and shared-event changes still ask here"],
                    detail: "Approving sends the browser back to claude.ai.")
                save(ApprovalBlock(request: connect) { _ in }.padding(16).frame(width: 460), "approval-connect")
            }
        }
    }
}
