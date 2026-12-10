import Darwin
import Foundation
import VivoTWSCore

private enum Command {
    case list, info, status, watch, set(ANCMode)
}

@main
struct VivoTWSCLI {
    static let usage = """
    VivoTWSCLI [--device UUID] [--verbose] list | info | watch | anc status | anc on | anc off | anc transparency
    list 搜索 vivo TWS Air3 Pro 并显示 CoreBluetooth UUID。
    watch 在前台显示状态并在已知耳机重现时恢复控制连接。
    --verbose 将 JSON 调试事件写入 stderr，命令结果输出到 stdout。
    """

    @MainActor
    static func main() async {
        var arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--help") || arguments.contains("-h") {
            print(usage)
            return
        }
        var id: UUID?
        var verbose = false
        while let option = arguments.first, option.hasPrefix("--") {
            arguments.removeFirst()
            switch option {
            case "--verbose": verbose = true
            case "--device":
                guard let value = arguments.first, let uuid = UUID(uuidString: value) else { usageError() }
                arguments.removeFirst()
                id = uuid
            default: usageError()
            }
        }

        let command: Command
        switch arguments {
        case ["list"] where id == nil: command = .list
        case ["info"]: command = .info
        case ["watch"]: command = .watch
        case ["anc", "status"]: command = .status
        case let args where args.count == 2 && args[0] == "anc":
            guard let mode = ANCMode(argument: args[1]) else { usageError() }
            command = .set(mode)
        default: usageError()
        }

        let logger: (String, [String: String]) -> Void = { event, fields in
            if verbose { log(event, fields) }
        }
        do {
            if case .watch = command {
                try await watch(id: id, logger: logger)
            } else {
                try await run(command, using: GATTConnection(log: logger), id: id)
            }
        } catch {
            log("command_failed", ["detail": error.localizedDescription])
            exit(1)
        }
    }

    @MainActor
    private static func run(_ command: Command, using connection: GATTConnection, id: UUID?) async throws {
        defer { connection.close() }
        if case .list = command {
            let devices = try await connection.list()
            for device in devices {
                print("\(device.id.uuidString)\t\(device.name)\t\(device.connected ? "系统已发现服务" : "可连接广告")")
            }
            if devices.isEmpty { print("未发现 vivo TWS Air3 Pro") }
            return
        }
        try await connection.open(id: id)
        let air3Pro = Air3Pro(connection: connection)
        switch command {
        case .list, .watch: break
        case .info:
            let info = try await air3Pro.info()
            print("型号  \(connection.device?.name ?? "") · \(info.model.code) / \(info.model.variant)")
            print("固件  \(info.firmware)")
            print(batteryLine(info.battery))
        case .status:
            print(try await air3Pro.status().argument)
        case .set(let mode):
            let result = try await air3Pro.setMode(mode)
            let confirmation = result.previous == result.current ? "already_selected" : "ack_and_readback"
            print("\(result.current.argument) (\(confirmation), previous=\(result.previous.argument))")
        }
    }

    @MainActor
    private static func watch(id: UUID?, logger: @escaping (String, [String: String]) -> Void) async throws {
        var target = id
        var hasConnected = false
        var failures = 0
        while true {
            let connection = GATTConnection(log: logger)
            defer { connection.close() }
            do {
                try await connection.open(id: target, waitForDevice: hasConnected)
                let air3Pro = Air3Pro(connection: connection)
                let snapshot = try await air3Pro.snapshot()
                target = connection.device?.id
                hasConnected = target != nil
                failures = 0
                watchLine("已连接 · \(snapshot.mode.title) · \(batteryLine(snapshot.battery))")
                air3Pro.onMode = { watchLine("降噪模式 · \($0.title)") }
                air3Pro.onBattery = { watchLine(batteryLine($0)) }
                try await connection.waitForDisconnect()
            } catch {
                connection.close()
                guard hasConnected, !Task.isCancelled else { throw error }
                failures += 1
                watchLine("控制连接中断 · \(error.localizedDescription) · 等待耳机重连")
                let audio = AudioDeviceChanges()
                if !audio.hasEarbudOutput() {
                    try await audio.waitForEarbudOutput()
                    logger("earbud_audio_available", [:])
                    failures = 0
                }
                guard failures <= 3 else { throw error }
                try await Task.sleep(for: .seconds(1 << max(failures, 1)))
            }
        }
    }

    private static func batteryLine(_ battery: Battery) -> String {
        "电量 左 \(percent(battery.left))  右 \(percent(battery.right))  盒 \(percent(battery.chargingCase))"
    }

    private static func watchLine(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    private static func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "未知" }

    private static func log(_ event: String, _ fields: [String: String]) {
        var entry = fields
        entry["event"] = event
        entry["time"] = ISO8601DateFormatter().string(from: Date())
        if let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) {
            FileHandle.standardError.write(data + Data([0x0A]))
        }
    }

    private static func usageError() -> Never {
        FileHandle.standardError.write(Data((usage + "\n").utf8))
        exit(2)
    }
}
