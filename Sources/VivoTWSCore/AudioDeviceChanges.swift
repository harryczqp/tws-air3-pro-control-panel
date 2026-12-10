import CoreAudio
import Foundation

@MainActor
public final class AudioDeviceChanges {
    public init() {}
    private var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private var listener: AudioObjectPropertyListenerBlock?
    private let system = AudioObjectID(kAudioObjectSystemObject)

    @discardableResult
    public func start(onChange: @escaping @MainActor () -> Void) -> Bool {
        guard listener == nil else { return false }
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { onChange() }
        }
        let status = AudioObjectAddPropertyListenerBlock(system, &address, .main, block)
        if status == noErr { listener = block }
        return status == noErr
    }

    public func stop() {
        guard let listener else { return }
        AudioObjectRemovePropertyListenerBlock(system, &address, .main, listener)
        self.listener = nil
    }

    public func hasEarbudOutput() -> Bool {
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return false }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        let status = devices.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return kAudioHardwareBadPropertySizeError }
            return AudioObjectGetPropertyData(system, &address, 0, nil, &size, baseAddress)
        }
        return status == noErr && devices.contains(where: isEarbudOutput)
    }

    public func waitForEarbudOutput() async throws {
        let (events, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        guard start(onChange: { continuation.yield(()) }) else {
            throw VivoError.transport("无法订阅 macOS 音频设备变化")
        }
        defer {
            stop()
            continuation.finish()
        }
        if hasEarbudOutput() { return }
        for await _ in events where hasEarbudOutput() { return }
        throw CancellationError()
    }

    private func isEarbudOutput(_ device: AudioObjectID) -> Bool {
        var streams = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &size) == noErr, size > 0 else { return false }
        var nameProperty = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: name))
        guard AudioObjectGetPropertyData(device, &nameProperty, 0, nil, &size, &name) == noErr,
              let name = name?.takeRetainedValue() else { return false }
        return (name as String).lowercased().filter { $0.isLetter || $0.isNumber } == "vivotwsair3pro"
    }
}
