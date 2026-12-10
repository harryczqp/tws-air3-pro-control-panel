import Foundation

@MainActor
public final class Air3Pro {
    private let exchange: (GAIAFrame, Query) async throws -> GAIAFrame
    private let log: (String, [String: String]) -> Void
    private var handshaken = false
    private var busy = false

    public var onMode: ((ANCMode) -> Void)?
    public var onBattery: ((Battery) -> Void)?

    public convenience init(connection: GATTConnection) {
        self.init(exchange: connection.exchange, log: connection.log)
        connection.onReport = { [weak self] frame in
            if let mode = try? frame.noiseMode() { self?.onMode?(mode) }
            if let battery = try? frame.battery() { self?.onBattery?(battery) }
        }
    }

    init(exchange: @escaping (GAIAFrame, Query) async throws -> GAIAFrame,
         log: @escaping (String, [String: String]) -> Void = { _, _ in }) {
        self.exchange = exchange
        self.log = log
    }

    public func status() async throws -> ANCMode {
        try await operation { try (await read(.mode)).noiseMode() }
    }

    public func snapshot() async throws -> (mode: ANCMode, battery: Battery) {
        try await operation {
            let mode = try (await read(.mode)).noiseMode()
            let battery = try (await read(.battery)).battery()
            return (mode, battery)
        }
    }

    public func info() async throws -> (model: DeviceModel, firmware: String, battery: Battery) {
        try await operation {
            let model = try (await read(.model)).model()
            let firmware = try (await read(.firmware)).firmware()
            let battery = try (await read(.battery)).battery()
            return (model, firmware, battery)
        }
    }

    public func setMode(_ mode: ANCMode) async throws -> (previous: ANCMode, current: ANCMode) {
        try await operation {
            let model = try (await read(.model)).model()
            guard model.isVerifiedAir3Pro else { throw VivoError.unverifiedModel(model.code) }
            let previous = try (await read(.mode)).noiseMode()
            if previous == mode { return (previous, previous) }

            do {
                let acknowledgment = try await exchange(.setMode(mode), .setMode)
                let accepted = try acknowledgment.noiseMode(acknowledgment: true)
                guard accepted == mode else { throw VivoError.modeMismatch(mode, accepted) }
                let confirmed = try (await read(.mode)).noiseMode()
                guard confirmed == mode else { throw VivoError.modeMismatch(mode, confirmed) }
                return (previous, confirmed)
            } catch {
                throw VivoError.changeUnconfirmed(error.localizedDescription)
            }
        }
    }

    private func operation<T>(_ body: () async throws -> T) async throws -> T {
        guard !busy else { throw VivoError.busy }
        busy = true
        defer { busy = false }
        if !handshaken {
            try (await read(.handshake)).handshake()
            handshaken = true
        }
        return try await body()
    }

    private func read(_ query: Query) async throws -> GAIAFrame {
        do {
            return try await exchange(query.frame, query)
        } catch VivoError.timeout {
            log("read_retry", ["command": hex(query.command), "attempt": "2"])
            return try await exchange(query.frame, query)
        }
    }
}
