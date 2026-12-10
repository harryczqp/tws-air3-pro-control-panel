import Foundation
import OSLog
import Observation
import VivoTWSCore
import VivoTWSWidgetData
import WidgetKit

@MainActor
@Observable
final class MenuModel {
    enum Phase: Equatable {
        case connecting
        case connected
        case waiting
        case unavailable

        var text: String {
            switch self {
            case .connecting: "正在连接"
            case .connected: "控制已连接"
            case .waiting: "等待耳机重连"
            case .unavailable: "控制未连接"
            }
        }
    }

    static let logger = Logger(subsystem: "local.vivotws.menu", category: "bluetooth")
    private static let savedDeviceKey = "earbudID"
    private static let statusRefreshInterval = Duration.seconds(60)

    private(set) var phase = Phase.connecting { didSet { scheduleWidgetUpdate() } }
    private(set) var mode: ANCMode? { didSet { scheduleWidgetUpdate() } }
    private(set) var battery: Battery? { didSet { scheduleWidgetUpdate() } }
    private(set) var message: String?
    private(set) var busy = false
    private(set) var choices: [Earbud] = []

    @ObservationIgnored private var widgetUpdate: Task<Void, Never>?
    @ObservationIgnored private var lastWidgetStatus: WidgetStatus?
    @ObservationIgnored private let audioDevices = AudioDeviceChanges()
    @ObservationIgnored private var hasEarbudOutput = false
    @ObservationIgnored private var selectedID: UUID?
    @ObservationIgnored private var connection: GATTConnection?
    @ObservationIgnored private var air3Pro: Air3Pro?
    @ObservationIgnored private var lifecycle: Task<Void, Never>?
    @ObservationIgnored private var action: Task<Void, Never>?

    func start() {
        hasEarbudOutput = audioDevices.hasEarbudOutput()
        audioDevices.start { [weak self] in self?.audioDevicesChanged() }
        let id = savedID
        connect(to: id, waitForDevice: id != nil && !hasEarbudOutput)
    }

    private func audioDevicesChanged() {
        let available = audioDevices.hasEarbudOutput()
        guard available != hasEarbudOutput else { return }
        hasEarbudOutput = available
        guard choices.isEmpty else { return }

        // A new audio endpoint can arrive while the old GATT connect is still pending.
        // Restart this app's session so discovery and handshake use the new transport.
        if available, phase != .connected {
            Self.logger.info("earbud_audio_available")
            connect(to: selectedID, waitForDevice: false)
        } else if !available, let selectedID, phase == .connected || phase == .connecting {
            Self.logger.info("earbud_audio_gone")
            connect(to: selectedID, waitForDevice: true)
        }
    }

    private var savedID: UUID? {
        UserDefaults.standard.string(forKey: Self.savedDeviceKey).flatMap(UUID.init(uuidString:))
    }

    func stop() {
        audioDevices.stop()
        stopSession()
        widgetUpdate?.cancel()
        publishWidget(WidgetStatus(connected: false))
    }

    private func scheduleWidgetUpdate() {
        guard widgetUpdate == nil else { return }
        widgetUpdate = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.widgetUpdate = nil
            self.publishCurrentStatus()
        }
    }

    private func publishCurrentStatus(force: Bool = false) {
        let connected = phase == .connected
        publishWidget(WidgetStatus(connected: connected,
                                   mode: connected ? mode?.title : nil,
                                   left: connected ? battery?.left : nil,
                                   right: connected ? battery?.right : nil), force: force)
    }

    private func publishWidget(_ status: WidgetStatus, force: Bool = false) {
        guard force || status != lastWidgetStatus else { return }
        do {
            try WidgetStore.write(status)
            lastWidgetStatus = status
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
            Self.logger.info("widget_reload_requested mode=\(status.mode ?? "unknown", privacy: .public)")
        } catch {
            Self.logger.error("widget_snapshot_failed \(error.localizedDescription, privacy: .public)")
        }
    }

    private func stopSession() {
        lifecycle?.cancel()
        action?.cancel()
        connection?.close()
        lifecycle = nil
        action = nil
        connection = nil
        air3Pro = nil
        busy = false
    }

    func refresh() {
        guard let air3Pro else {
            reconnect()
            return
        }
        refreshStatus(using: air3Pro, manual: true)
    }

    private func refreshStatus(using session: Air3Pro, manual: Bool) {
        perform(reportFailure: manual, recoverReadTimeout: true) { model in
            let snapshot = try await session.snapshot()
            try Task.checkCancellation()
            model.mode = snapshot.mode
            model.battery = snapshot.battery
            model.publishCurrentStatus(force: manual)
            Self.logger.info("refresh_complete manual=\(manual, privacy: .public)")
        }
    }

    private func startStatusRefresh(for session: Air3Pro) -> Task<Void, Never> {
        Task { [weak self, weak session] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: Self.statusRefreshInterval, tolerance: .seconds(5))
                } catch { return }
                guard let self, let session, self.air3Pro === session, self.phase == .connected else { return }
                self.refreshStatus(using: session, manual: false)
            }
        }
    }

    func reconnect() {
        Self.logger.info("reconnect_requested")
        connect(to: selectedID ?? savedID, waitForDevice: false)
    }

    func choose(_ device: Earbud) { connect(to: device.id, waitForDevice: false) }

    @discardableResult
    func setMode(_ requested: ANCMode) -> Bool {
        guard let air3Pro, phase == .connected, !busy else { return false }
        perform { model in
            let result = try await air3Pro.setMode(requested)
            try Task.checkCancellation()
            model.mode = result.current
            model.publishCurrentStatus()
            Self.logger.info("mode_confirmed \(result.current.argument, privacy: .public)")
        }
        return true
    }

    private func perform(reportFailure: Bool = true, recoverReadTimeout: Bool = false,
                         _ operation: @escaping @MainActor (MenuModel) async throws -> Void) {
        guard let connection, phase == .connected, !busy else { return }
        busy = true
        if reportFailure { message = nil }
        action = Task { [weak self, weak connection] in
            guard let self, let connection, self.connection === connection else { return }
            defer { if self.connection === connection { self.busy = false } }
            do {
                try await operation(self)
            } catch {
                guard self.connection === connection, !Task.isCancelled else { return }
                if case VivoError.changeUnconfirmed = error { self.mode = nil }
                if reportFailure { self.message = error.localizedDescription }
                Self.logger.error("operation_failed \(error.localizedDescription, privacy: .public)")
                if recoverReadTimeout, case VivoError.timeout = error {
                    Self.logger.info("reconnect_after_read_timeout")
                    connection.close()
                }
            }
        }
    }

    private func connect(to id: UUID?, waitForDevice: Bool) {
        stopSession()
        selectedID = id
        mode = nil
        battery = nil
        choices = []
        message = nil
        phase = waitForDevice ? .waiting : .connecting
        lifecycle = Task { [weak self] in
            await self?.maintainConnection(to: id, waitForDevice: waitForDevice)
        }
    }

    private func maintainConnection(to id: UUID?, waitForDevice: Bool) async {
        var target = id
        var waitForDevice = waitForDevice
        var consecutiveFailures = 0
        while !Task.isCancelled {
            let link = GATTConnection { event, fields in
                let detail = fields.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: " ")
                Self.logger.info("\(event, privacy: .public) \(detail, privacy: .public)")
            }
            connection = link
            defer { link.close() }
            do {
                try await link.open(id: target, waitForDevice: waitForDevice)
                let session = Air3Pro(connection: link)
                let snapshot = try await session.snapshot()
                try Task.checkCancellation()
                if let device = link.device {
                    target = device.id
                    selectedID = device.id
                    UserDefaults.standard.set(device.id.uuidString, forKey: Self.savedDeviceKey)
                }
                waitForDevice = target != nil
                consecutiveFailures = 0
                air3Pro = session
                mode = snapshot.mode
                battery = snapshot.battery
                message = nil
                phase = .connected
                session.onMode = { [weak self] mode in
                    guard let self, self.phase == .connected, !self.busy else { return }
                    self.mode = mode
                }
                session.onBattery = { [weak self] battery in self?.battery = battery }
                Self.logger.info("snapshot_ready mode=\(snapshot.mode.argument, privacy: .public)")
                let statusRefresh = startStatusRefresh(for: session)
                defer { statusRefresh.cancel() }
                try await link.waitForDisconnect()
            } catch {
                guard !Task.isCancelled, connection === link else { return }
                action?.cancel()
                action = nil
                busy = false
                air3Pro = nil
                mode = nil
                battery = nil
                message = error.localizedDescription
                Self.logger.info("session_failed \(error.localizedDescription, privacy: .public)")
                if case VivoError.multipleDevices = error {
                    phase = .unavailable
                    if let discovered = try? await link.list(), !Task.isCancelled, connection === link {
                        choices = discovered
                    }
                    return
                }
                link.close()
                consecutiveFailures = min(consecutiveFailures + 1, 4)
                guard target != nil, Self.isRetryable(error) else {
                    phase = .unavailable
                    return
                }
                waitForDevice = !hasEarbudOutput
                phase = .waiting
                let delay = consecutiveFailures <= 3 ? 1 << consecutiveFailures : 30
                Self.logger.info("reconnect_scheduled seconds=\(delay, privacy: .public) waitForDevice=\(waitForDevice, privacy: .public)")
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }

    private static func isRetryable(_ error: Error) -> Bool {
        guard case VivoError.bluetoothUnavailable = error else { return true }
        return false
    }
}
