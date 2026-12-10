import AppKit
import CoreServices
import ServiceManagement
import SwiftUI
import VivoTWSCore
import VivoTWSWidgetData

@MainActor
private final class MenuAppDelegate: NSObject, NSApplicationDelegate {
    let model = MenuModel()
    private var controlWindow: NSWindowController?
    private var receivedWidgetMode = false
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "VivoTWSControls"
        item.button?.image = NSImage(systemSymbolName: "earbuds", accessibilityDescription: "Vivo TWS 控制")
        item.button?.setAccessibilityLabel("Vivo TWS 控制")
        item.button?.toolTip = "Vivo TWS 控制"
        item.button?.target = self
        item.button?.action = #selector(openFromStatusItem(_:))
        statusItem = item
        model.start()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let launchReason = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))
        if !receivedWidgetMode, launchReason?.enumCodeValue != OSType(keyAELaunchedAsLogInItem) {
            showControls()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showControls()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url == WidgetStore.controlURL {
                showControls()
            } else if let selection = WidgetMode(url: url), let mode = ANCMode(argument: selection.rawValue) {
                receivedWidgetMode = true
                MenuModel.logger.info("widget_mode_requested \(mode.argument, privacy: .public)")
                if !model.setMode(mode), !WidgetMode.isBackgroundRequest(url) {
                    showControls()
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }

    @objc private func openFromStatusItem(_ sender: NSStatusBarButton) {
        let anchor = sender.window.map { $0.convertToScreen(sender.convert(sender.bounds, to: nil)) }
        showControls(near: anchor)
    }

    func showControls(near anchor: NSRect? = nil) {
        if controlWindow == nil {
            let content = NSHostingController(rootView: ControlPanel(model: model))
            let window = NSWindow(contentViewController: content)
            window.title = "Vivo TWS"
            window.styleMask = [.titled, .closable, .miniaturizable]
            // The menu bar is shared by Spaces. Keep the same panel available on each one,
            // including when the status item is opened from a full-screen Space.
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.tabbingMode = .disallowed
            window.isReleasedWhenClosed = false
            window.center()
            controlWindow = NSWindowController(window: window)
        }
        if let anchor, let window = controlWindow?.window,
           let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY)) }) {
            let bounds = screen.visibleFrame
            let x = min(max(anchor.midX - window.frame.width / 2, bounds.minX), bounds.maxX - window.frame.width)
            window.setFrameTopLeftPoint(NSPoint(x: x, y: min(anchor.minY - 6, bounds.maxY)))
        }
        controlWindow?.window?.deminiaturize(nil)
        controlWindow?.showWindow(nil)
        NSApplication.shared.activate()
        controlWindow?.window?.makeKeyAndOrderFront(nil)
    }
}

@main
struct VivoTWSMenu {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = MenuAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

struct LoginControls: View {
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        Group {
            Toggle("登录时启动", isOn: Binding(
                get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                set: changeLoginItem
            ))
            if loginStatus == .requiresApproval {
                Button("在系统设置中批准") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let loginError { Text(loginError) }
        }
        .onAppear { loginStatus = SMAppService.mainApp.status }
    }

    private func changeLoginItem(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }
}

func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "—" }
