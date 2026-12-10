import Darwin
import Foundation

public struct WidgetStatus: Codable, Equatable, Sendable {
    public let connected: Bool
    public let mode: String?
    public let left: Int?
    public let right: Int?

    public init(connected: Bool, mode: String? = nil, left: Int? = nil, right: Int? = nil) {
        self.connected = connected
        self.mode = mode
        self.left = left
        self.right = right
    }
}

public struct WidgetSnapshot: Codable, Sendable {
    public let status: WidgetStatus
    public let date: Date
}

public enum WidgetMode: String, CaseIterable, Sendable {
    case on, off, transparency

    public var title: String {
        switch self {
        case .on: "降噪"
        case .off: "关闭"
        case .transparency: "通透"
        }
    }

    public var url: URL { URL(string: "vivotws://mode/\(rawValue)")! }

    public var backgroundURL: URL { URL(string: "vivotws://widget-mode/\(rawValue)")! }

    public static func isBackgroundRequest(_ url: URL) -> Bool { url.host == "widget-mode" }

    public init?(url: URL) {
        guard let mode = Self.allCases.first(where: { $0.url == url || $0.backgroundURL == url }) else { return nil }
        self = mode
    }
}

public enum WidgetStore {
    public static let kind = "VivoTWSEarbudStatus"
    public static let controlURL = URL(string: "vivotws://controls")!

    private static var snapshotURL: URL? {
        let files = FileManager.default
        if let group = Bundle.main.object(forInfoDictionaryKey: "VivoTWSAppGroup") as? String {
            return files.containerURL(forSecurityApplicationGroupIdentifier: group)?
                .appendingPathComponent("earbuds.json", isDirectory: false)
        }
        // Foundation reports the sandbox container as home inside the extension.
        var account = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var storage = [CChar](repeating: 0, count: max(16_384, sysconf(_SC_GETPW_R_SIZE_MAX)))
        let home = storage.withUnsafeMutableBufferPointer { buffer -> String? in
            guard getpwuid_r(getuid(), &account, buffer.baseAddress, buffer.count, &result) == 0,
                  result != nil, let path = account.pw_dir else { return nil }
            return String(cString: path)
        }
        return home.map { URL(fileURLWithPath: $0, isDirectory: true) }
            .map { $0.appendingPathComponent("Library/Application Support/VivoTWS/Widget/earbuds.json", isDirectory: false) }
    }

    public static func read() -> WidgetSnapshot? {
        guard let url = snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    public static func write(_ state: WidgetStatus) throws {
        guard let url = snapshotURL else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let snapshot = WidgetSnapshot(status: state, date: .now)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }
}
