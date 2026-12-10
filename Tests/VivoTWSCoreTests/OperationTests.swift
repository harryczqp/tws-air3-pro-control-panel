import Testing
@testable import VivoTWSCore

@MainActor
private final class Responses {
    var requests: [GAIAFrame] = []
    private var replies: [Result<GAIAFrame, VivoError>]

    init(_ replies: [Result<GAIAFrame, VivoError>]) { self.replies = replies }

    func exchange(_ frame: GAIAFrame, expecting query: Query) async throws -> GAIAFrame {
        requests.append(frame)
        #expect(frame.command == query.command)
        guard !replies.isEmpty else { throw VivoError.invalidResponse("Unexpected request in test") }
        return try replies.removeFirst().get()
    }
}

private func handshake(status: UInt8 = 0) -> Result<GAIAFrame, VivoError> {
    .success(GAIAFrame(vendor: 0xA, command: 0x8300, payload: [status, 3, 3, 1]))
}

private func mode(_ mode: ANCMode, command: UInt16 = 0x8230) -> Result<GAIAFrame, VivoError> {
    .success(GAIAFrame(vendor: 0x1B, command: command, payload: [0, mode.rawValue, 4, 0]))
}

private let model = Result<GAIAFrame, VivoError>.success(
    GAIAFrame(vendor: 0x1B, command: 0x821B, payload: [0, 8] + Array("DPD2431A".utf8) + [0])
)

@Test @MainActor func aWriteRequiresHandshakeModelAndStatus() async {
    let rejected = Responses([handshake(status: 1)])
    await #expect(throws: VivoError.self) { try await Air3Pro(exchange: rejected.exchange).setMode(.on) }
    #expect(rejected.requests.map(\.command) == [0x0300])

    let invalidStatus = Responses([handshake(), model, mode(.off, command: 0x8130)])
    await #expect(throws: VivoError.self) { try await Air3Pro(exchange: invalidStatus.exchange).setMode(.on) }
    #expect(invalidStatus.requests.map(\.command) == [0x0300, 0x021B, 0x0230])

    let unknownModel = Responses([handshake(), .success(GAIAFrame(vendor: 0x1B, command: 0x821B, payload: [0, 1, 0x41, 0]))])
    await #expect(throws: VivoError.self) { try await Air3Pro(exchange: unknownModel.exchange).setMode(.on) }
    #expect(unknownModel.requests.map(\.command) == [0x0300, 0x021B])
}

@Test @MainActor func setSuccessRequiresMatchingACKAndReadback() async throws {
    let replies = Responses([handshake(), model, mode(.off), mode(.on, command: 0x8130), mode(.on)])
    let switched = try await Air3Pro(exchange: replies.exchange).setMode(.on)
    #expect(switched.previous == .off)
    #expect(switched.current == .on)
    #expect(replies.requests.map(\.command) == [0x0300, 0x021B, 0x0230, 0x0130, 0x0230])

    let mismatch = Responses([handshake(), model, mode(.off), mode(.on, command: 0x8130), mode(.off)])
    await #expect(throws: VivoError.self) { try await Air3Pro(exchange: mismatch.exchange).setMode(.on) }
    #expect(mismatch.requests.filter { $0.command == 0x0130 }.count == 1)
}

@Test @MainActor func onlyReadTimeoutsAreRetried() async throws {
    let read = Responses([handshake(), .failure(.timeout("status")), mode(.off)])
    #expect(try await Air3Pro(exchange: read.exchange).status() == .off)
    #expect(read.requests.map(\.command) == [0x0300, 0x0230, 0x0230])

    let write = Responses([handshake(), model, mode(.off), .failure(.timeout("ACK"))])
    await #expect(throws: VivoError.self) { try await Air3Pro(exchange: write.exchange).setMode(.on) }
    #expect(write.requests.map(\.command) == [0x0300, 0x021B, 0x0230, 0x0130])
}

@Test @MainActor func skipsUnchangedModeAndNeverReplaysAfterDisconnect() async throws {
    let unchanged = Responses([handshake(), model, mode(.off)])
    let result = try await Air3Pro(exchange: unchanged.exchange).setMode(.off)
    #expect(result.previous == .off)
    #expect(result.current == .off)
    #expect(unchanged.requests.map(\.command) == [0x0300, 0x021B, 0x0230])

    let disconnected = Responses([handshake(), model, mode(.off), mode(.on, command: 0x8130), .failure(.disconnected)])
    await #expect(throws: VivoError.self) { try await Air3Pro(exchange: disconnected.exchange).setMode(.on) }
    #expect(disconnected.requests.map(\.command) == [0x0300, 0x021B, 0x0230, 0x0130, 0x0230])
}
