import Foundation
import Testing
@testable import VivoTWSCore

@Test func air3ProCommands() {
    #expect(Query.handshake.frame.gatt == Data([0x00, 0x0A, 0x03, 0x00]))
    #expect(Query.mode.frame.gatt == Data([0x00, 0x1B, 0x02, 0x30]))
    #expect(Query.battery.frame.gatt == Data([0x00, 0x1B, 0x02, 0x07]))
    for (index, mode) in ANCMode.allCases.enumerated() {
        #expect(GAIAFrame.setMode(mode).gatt == Data([0x00, 0x1B, 0x01, 0x30, UInt8(index), 0x04, 0x00]))
    }
}

@Test func parsesHardwareResponses() throws {
    try GAIAFrame(vendor: 0xA, command: 0x8300, payload: [0, 3, 3, 1]).handshake()
    let battery = try #require(GAIAFrame(gatt: Data([0, 0x1B, 0x82, 7, 0, 83, 82, 255, 2]))).battery()
    #expect(battery == Battery(left: 83, right: 82, chargingCase: nil, chargingFlags: 2))
    let model = try GAIAFrame(vendor: 0x1B, command: 0x821B, payload: [0, 8] + Array("DPD2431A".utf8) + [5] + Array("VV96D".utf8)).model()
    #expect(model.isVerifiedAir3Pro)
    #expect(model.variant == "VV96D")
    #expect(try GAIAFrame(vendor: 0x1B, command: 0x821C, payload: [0, 1, 2, 3, 4, 5, 9, 12, 13, 17, 18, 21, 19]).firmware() == "2.5.9")
}

@Test func distinguishesACKFromStatusAndRejectsInvalidResponses() throws {
    let ack = GAIAFrame(vendor: 0x1B, command: 0x8130, payload: [0, 2, 4, 0])
    #expect(try ack.noiseMode(acknowledgment: true) == .transparency)
    #expect(throws: VivoError.self) { try ack.noiseMode() }
    #expect(GAIAFrame(gatt: Data([0, 0x1B, 0x82])) == nil)
    for payload: [UInt8] in [[1, 0, 4, 0], [0], [0, 3, 4, 0], [0, 0, 3, 1]] {
        #expect(throws: VivoError.self) { try GAIAFrame(vendor: 0x1B, command: 0x8230, payload: payload).noiseMode() }
    }
    #expect(throws: VivoError.self) { try GAIAFrame(vendor: 0x1B, command: 0x821B, payload: [0, 8, 0x41]).model() }
}
