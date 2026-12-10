import Foundation

public enum ANCMode: UInt8, CaseIterable, Sendable {
    case on = 0
    case off = 1
    case transparency = 2

    public init?(argument: String) {
        guard let mode = Self.allCases.first(where: { $0.argument == argument }) else { return nil }
        self = mode
    }

    public var argument: String {
        switch self {
        case .on: "on"
        case .off: "off"
        case .transparency: "transparency"
        }
    }

    public var title: String {
        switch self {
        case .on: "降噪"
        case .off: "关闭"
        case .transparency: "通透"
        }
    }
}

public struct Battery: Sendable, Equatable {
    public let left: Int?
    public let right: Int?
    public let chargingCase: Int?
    public let chargingFlags: UInt8
}

public struct DeviceModel: Sendable, Equatable {
    public let code: String
    public let variant: String

    var isVerifiedAir3Pro: Bool { code == "DPD2431A" }
}

struct GAIAFrame: Equatable, Sendable {
    let vendor: UInt16
    let command: UInt16
    let payload: [UInt8]

    init(vendor: UInt16, command: UInt16, payload: [UInt8] = []) {
        self.vendor = vendor
        self.command = command
        self.payload = payload
    }

    var gatt: Data {
        Data([UInt8(vendor >> 8), UInt8(truncatingIfNeeded: vendor),
              UInt8(command >> 8), UInt8(truncatingIfNeeded: command)] + payload)
    }

    init?(gatt: Data) {
        let bytes = [UInt8](gatt)
        guard bytes.count >= 4 else { return nil }
        vendor = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        command = UInt16(bytes[2]) << 8 | UInt16(bytes[3])
        payload = Array(bytes.dropFirst(4))
    }
}

struct Query {
    let vendor: UInt16
    let command: UInt16
    var response: UInt16 { command | 0x8000 }
    var frame: GAIAFrame { GAIAFrame(vendor: vendor, command: command) }

    static let handshake = Query(vendor: 0x000A, command: 0x0300)
    static let mode = Query(vendor: 0x001B, command: 0x0230)
    static let battery = Query(vendor: 0x001B, command: 0x0207)
    static let model = Query(vendor: 0x001B, command: 0x021B)
    static let firmware = Query(vendor: 0x001B, command: 0x021C)
    static let setMode = Query(vendor: 0x001B, command: 0x0130)

    func validate(_ frame: GAIAFrame) throws {
        guard frame.vendor == vendor, frame.command == response, let status = frame.payload.first else {
            throw VivoError.invalidResponse("\(hex(response)) 的响应头不完整或不匹配")
        }
        guard status == 0 else { throw VivoError.rejected(response, status) }
    }
}

func hex(_ value: UInt16) -> String { String(format: "0x%04X", value) }

extension GAIAFrame {
    static func setMode(_ mode: ANCMode) -> Self {
        Self(vendor: Query.setMode.vendor, command: Query.setMode.command, payload: [mode.rawValue, 4, 0])
    }

    func handshake() throws {
        try Query.handshake.validate(self)
        guard payload.count >= 4, payload[1] == 3, payload[2] == 3 else {
            throw VivoError.invalidResponse("握手参数不符合已验证的 Air3 Pro 协议")
        }
    }

    func noiseMode(acknowledgment: Bool = false) throws -> ANCMode {
        try (acknowledgment ? Query.setMode : Query.mode).validate(self)
        guard payload.count == 4, payload[2] == 4, payload[3] == 0, let mode = ANCMode(rawValue: payload[1]) else {
            throw VivoError.invalidResponse("降噪响应的模式或参数不符合 Air3 Pro")
        }
        return mode
    }

    func battery() throws -> Battery {
        try Query.battery.validate(self)
        guard payload.count == 5, payload[1...3].allSatisfy({ $0 <= 100 || $0 == 0xFF }) else {
            throw VivoError.invalidResponse("电量响应格式无效")
        }
        let percentages = payload[1...3].map { $0 == 0xFF ? nil : Int($0) }
        return Battery(left: percentages[0], right: percentages[1], chargingCase: percentages[2], chargingFlags: payload[4])
    }

    func model() throws -> DeviceModel {
        try Query.model.validate(self)
        guard payload.count > 2 else { throw VivoError.invalidResponse("型号载荷为空") }
        let variantLengthIndex = 2 + Int(payload[1])
        guard variantLengthIndex < payload.count,
              variantLengthIndex + 1 + Int(payload[variantLengthIndex]) == payload.count,
              let code = String(bytes: payload[2..<variantLengthIndex], encoding: .ascii), !code.isEmpty,
              let variant = String(bytes: payload.dropFirst(variantLengthIndex + 1), encoding: .ascii) else {
            throw VivoError.invalidResponse("型号响应的长度字段无效")
        }
        return DeviceModel(code: code, variant: variant)
    }

    func firmware() throws -> String {
        try Query.firmware.validate(self)
        guard payload.count >= 7, Array(payload.prefix(2)) == [0, 1] else {
            throw VivoError.invalidResponse("固件响应的二进制格式未知")
        }
        let components = [payload[2], payload[5], payload[6]]
        guard components.allSatisfy({ $0 <= 99 }) else { throw VivoError.invalidResponse("固件版本字段无效") }
        return components.map(String.init).joined(separator: ".")
    }
}
