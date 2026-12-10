import AppIntents
import AppKit
import Foundation
import OSLog
import VivoTWSWidgetData

struct WidgetNoiseModeIntent: AppIntent {
    static let title: LocalizedStringResource = "切换 Vivo TWS 降噪模式"
    static let isDiscoverable = false
    static let openAppWhenRun = false

    @Parameter(title: "模式") var mode: String

    init() {}

    init(mode: String) { self.mode = mode }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let selection = WidgetMode(rawValue: mode) else { return .result() }
        guard let appURL = NSRunningApplication.runningApplications(withBundleIdentifier: "local.vivotws.menu")
            .first?.bundleURL else {
            throw AppUnavailable()
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        let log = Logger(subsystem: "local.vivotws.menu", category: "widget")
        log.info("widget_background_intent \(selection.rawValue, privacy: .public)")
        _ = try await NSWorkspace.shared.open([selection.backgroundURL], withApplicationAt: appURL,
                                              configuration: configuration)
        return .result()
    }
}

private struct AppUnavailable: LocalizedError {
    var errorDescription: String? { "请先打开菜单栏中的 Vivo TWS。" }
}
