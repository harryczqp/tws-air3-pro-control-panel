import CoreBluetooth
import Foundation

public struct Earbud: Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let connected: Bool
}

@MainActor
public final class GATTConnection: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private let serviceID = CBUUID(string: "00001100-D102-11E1-9B23-00025B00A5A5")
    private let writerID = CBUUID(string: "00001101-D102-11E1-9B23-00025B00A5A5")
    private let notifierID = CBUUID(string: "00001102-D102-11E1-9B23-00025B00A5A5")
    private var central: CBCentralManager!
    private var candidates: [UUID: CBPeripheral] = [:]
    private var systemConnected: Set<UUID> = []
    private var peer: CBPeripheral?
    private var writer: CBCharacteristic?
    private var notifier: CBCharacteristic?
    private var ready = false
    private var waitingForPower = false
    private var setup: CheckedContinuation<Void, Error>?
    private var timer: Task<Void, Never>?
    private var pending: Exchange?
    private var disconnection: CheckedContinuation<Void, Error>?
    private var endReason: Error?
    let log: (String, [String: String]) -> Void

    public private(set) var device: Earbud?
    var onReport: ((GAIAFrame) -> Void)?

    private struct Exchange {
        let query: Query
        let continuation: CheckedContinuation<GAIAFrame, Error>
        var writeComplete = false
        var response: GAIAFrame?
    }

    public init(log: @escaping (String, [String: String]) -> Void = { _, _ in }) {
        self.log = log
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    public func list() async throws -> [Earbud] {
        try await waitForBluetooth()
        collectConnected()
        try await scan()
        collectConnected()
        return candidates.values.map { peripheral in
            Earbud(id: peripheral.identifier, name: peripheral.name ?? "vivo TWS Air3 Pro",
                   connected: systemConnected.contains(peripheral.identifier))
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    public func open(id: UUID? = nil, waitForDevice: Bool = false) async throws {
        if let endReason { throw endReason }
        guard peer == nil, setup == nil else { throw VivoError.busy }
        guard !waitForDevice || id != nil else { throw VivoError.deviceNotFound }
        try await waitForBluetooth(waitForPower: waitForDevice)
        collectConnected()
        if let id, candidates[id] == nil {
            candidates[id] = central.retrievePeripherals(withIdentifiers: [id]).first
        }
        if id.map({ candidates[$0] == nil }) ?? candidates.isEmpty { try await scan() }
        if id == nil, candidates.count > 1 { throw VivoError.multipleDevices }
        let candidate = if let id { candidates[id] } else { candidates.values.first }
        guard let peripheral = candidate else { throw VivoError.deviceNotFound }
        peer = peripheral
        device = Earbud(id: peripheral.identifier, name: peripheral.name ?? "vivo TWS Air3 Pro", connected: true)
        peripheral.delegate = self
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                setup = continuation
                if !waitForDevice { scheduleSetupTimeout("连接 GATT", seconds: 8) }
                log("connect", [:])
                central.connect(peripheral)
            }
        } onCancel: {
            Task { @MainActor in self.close() }
        }
    }

    public func close() { end(VivoError.disconnected, report: false) }

    public func waitForDisconnect() async throws {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            if let endReason { throw endReason }
            guard ready else { throw VivoError.disconnected }
            guard disconnection == nil else { throw VivoError.busy }
            try await withCheckedThrowingContinuation { disconnection = $0 }
        } onCancel: {
            Task { @MainActor in self.close() }
        }
    }

    func exchange(_ frame: GAIAFrame, expecting query: Query) async throws -> GAIAFrame {
        try Task.checkCancellation()
        guard ready, let peer, let writer else { throw VivoError.disconnected }
        guard pending == nil else { throw VivoError.busy }
        let data = frame.gatt
        guard data.count <= peer.maximumWriteValueLength(for: .withResponse) else {
            throw VivoError.transport("GAIA 消息超过 GATT 写入长度上限")
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending = Exchange(query: query, continuation: continuation)
                timer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    guard let self, let pending = self.pending else { return }
                    if pending.writeComplete {
                        self.finishExchange(.failure(VivoError.timeout(" \(hex(query.response)) 响应")))
                    } else {
                        self.end(VivoError.transport("等待 GATT 写入确认超时"))
                    }
                }
                log("gaia_send", ["vendor": hex(frame.vendor), "command": hex(frame.command)])
                peer.writeValue(data, for: writer, type: .withResponse)
            }
        } onCancel: {
            Task { @MainActor in self.close() }
        }
    }

    private static func matchesName(_ name: String?) -> Bool {
        name?.lowercased().filter { $0.isLetter || $0.isNumber } == "vivotwsair3pro"
    }

    private func collectConnected() {
        let connected = central.retrieveConnectedPeripherals(withServices: [serviceID])
        systemConnected = Set(connected.map(\.identifier))
        for peripheral in connected where Self.matchesName(peripheral.name) {
            candidates[peripheral.identifier] = peripheral
        }
    }

    private func scan() async throws {
        central.scanForPeripherals(withServices: nil)
        defer { central.stopScan() }
        try await Task.sleep(for: .seconds(4))
        guard central.state == .poweredOn else { throw stateError() }
    }

    private func waitForBluetooth(waitForPower: Bool = false) async throws {
        if let endReason { throw endReason }
        switch central.state {
        case .poweredOn: return
        case .unknown, .resetting, .poweredOff:
            guard central.state != .poweredOff || waitForPower else { throw stateError() }
            waitingForPower = waitForPower
            defer { waitingForPower = false }
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await withCheckedThrowingContinuation { continuation in
                    setup = continuation
                    if !waitForPower { scheduleSetupTimeout("系统蓝牙就绪", seconds: 8) }
                }
            } onCancel: {
                Task { @MainActor in self.close() }
            }
        default: throw stateError()
        }
    }

    private func stateError() -> VivoError {
        let detail: String
        switch central.state {
        case .unauthorized: detail = "请在系统设置 → 隐私与安全性 → 蓝牙中授权"
        case .poweredOff: detail = "蓝牙已关闭"
        case .unsupported: detail = "此 Mac 不支持 CoreBluetooth LE"
        default: detail = "系统状态 \(central.state.rawValue)"
        }
        return .bluetoothUnavailable(detail)
    }

    private func scheduleSetupTimeout(_ stage: String, seconds: Int) {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.end(VivoError.timeout(stage))
        }
    }

    private func finishSetup() {
        timer?.cancel()
        timer = nil
        let continuation = setup
        setup = nil
        continuation?.resume()
    }

    private func finishExchange(_ result: Result<GAIAFrame, Error>) {
        timer?.cancel()
        timer = nil
        let exchange = pending
        pending = nil
        exchange?.continuation.resume(with: result)
    }

    private func end(_ error: Error, report: Bool = true) {
        guard endReason == nil else { return }
        endReason = error
        ready = false
        disconnection?.resume(throwing: error)
        disconnection = nil
        let continuation = setup
        setup = nil
        continuation?.resume(throwing: error)
        finishExchange(.failure(error))
        central.stopScan()
        if let peer {
            peer.delegate = nil
            central.cancelPeripheralConnection(peer)
            self.peer = nil
        }
        writer = nil
        notifier = nil
        if report { log("link_ended", ["detail": error.localizedDescription]) }
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard endReason == nil else { return }
        log("bluetooth_state", ["state": String(central.state.rawValue)])
        switch central.state {
        case .poweredOn:
            if peer == nil { finishSetup() }
        case .unknown, .resetting:
            if peer != nil { end(stateError()) }
        case .poweredOff where waitingForPower: break
        default: end(stateError())
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard Self.matchesName(advertisementData[CBAdvertisementDataLocalNameKey] as? String) || Self.matchesName(peripheral.name),
              advertisementData[CBAdvertisementDataIsConnectable] as? Bool != false else { return }
        candidates[peripheral.identifier] = peripheral
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === peer else { return }
        scheduleSetupTimeout("发现 GATT 特征及订阅通知", seconds: 6)
        peripheral.discoverServices([serviceID])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === peer { end(error ?? VivoError.disconnected) }
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if peripheral === peer { end(error ?? VivoError.disconnected) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === peer else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            end(error ?? VivoError.transport("耳机未提供 vivo GATT 服务 1100"))
            return
        }
        peripheral.discoverCharacteristics([writerID, notifierID], for: service)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === peer, service.uuid == serviceID else { return }
        guard error == nil,
              let writer = service.characteristics?.first(where: { $0.uuid == writerID && $0.properties.contains(.write) }),
              let notifier = service.characteristics?.first(where: { $0.uuid == notifierID && $0.properties.contains(.notify) }) else {
            end(error ?? VivoError.transport("GATT 写入或通知特征的属性与 Air3 Pro 不匹配"))
            return
        }
        self.writer = writer
        self.notifier = notifier
        peripheral.setNotifyValue(true, for: notifier)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === peer, characteristic === notifier else { return }
        guard error == nil, characteristic.isNotifying else {
            end(error ?? VivoError.transport("GATT 通知订阅失败"))
            return
        }
        ready = true
        log("gatt_ready", [:])
        finishSetup()
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === peer, characteristic === writer, pending != nil else { return }
        if let error {
            end(error)
            return
        }
        pending?.writeComplete = true
        if let response = pending?.response { finishExchange(.success(response)) }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === peer, characteristic === notifier else { return }
        if let error {
            end(error)
            return
        }
        guard let data = characteristic.value, let frame = GAIAFrame(gatt: data) else {
            log("invalid_gatt_notification", [:])
            return
        }
        if let pending, frame.vendor == pending.query.vendor, frame.command == pending.query.response {
            log("gaia_response", ["vendor": hex(frame.vendor), "command": hex(frame.command)])
            if pending.writeComplete {
                finishExchange(.success(frame))
            } else if pending.response == nil {
                self.pending?.response = frame
            }
        } else {
            onReport?(frame)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard peripheral === peer, invalidatedServices.contains(where: { $0.uuid == serviceID }) else { return }
        end(VivoError.transport("系统报告 vivo GATT 服务已失效"))
    }
}
