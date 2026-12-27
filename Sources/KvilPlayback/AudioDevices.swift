import CoreAudio
import Foundation

public struct AudioOutput: Equatable, Sendable, Identifiable {
    /// Stable across reconnects and restarts.
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// The audio outputs of this Mac. Faked in tests (TEST-001).
protocol AudioDeviceSource: Sendable {
    func outputs() -> [AudioOutput]
    func defaultOutputID() -> String?
    /// Yields when outputs appear or disappear, or the system default changes.
    func changes() -> AsyncStream<Void>
}

/// Core Audio devices. Never sets a volume (AUD-007).
struct SystemAudioDevices: AudioDeviceSource {
    func outputs() -> [AudioOutput] {
        deviceIDs().compactMap { device in
            guard isUsable(device), let uid = string(device, kAudioDevicePropertyDeviceUID),
                let name = string(device, kAudioObjectPropertyName)
            else { return nil }
            return AudioOutput(id: uid, name: name)
        }
    }

    func defaultOutputID() -> String? {
        let device: AudioDeviceID? = value(
            AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, 0)
        return device.flatMap { string($0, kAudioDevicePropertyDeviceUID) }
    }

    func changes() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let queue = DispatchQueue(label: "io.github.arve.kvil.devices")
        for selector in [
            kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
        ] {
            // Listens for as long as the app runs.
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, queue
            ) { _, _ in continuation.yield() }
        }
        return stream
    }

    func device(_ uid: String) -> AudioDeviceID? {
        deviceIDs().first { string($0, kAudioDevicePropertyDeviceUID) == uid && isAlive($0) }
    }

    // MARK: - Sample rate (AUD-009)

    func rate(_ device: AudioDeviceID) -> Double? {
        value(device, kAudioDevicePropertyNominalSampleRate, 0.0)
    }

    func rates(_ device: AudioDeviceID) -> Set<Double> {
        let ranges: [AudioValueRange] = array(
            device, Self.address(kAudioDevicePropertyAvailableNominalSampleRates))
        let common = [44_100.0, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000]
        return Set(common.filter { rate in
            ranges.contains { $0.mMinimum <= rate && rate <= $0.mMaximum }
        })
    }

    /// Waits until the device has switched. Gives up after two seconds.
    func setRate(_ device: AudioDeviceID, _ rate: Double) {
        guard self.rate(device) != rate else { return }
        var address = Self.address(kAudioDevicePropertyNominalSampleRate)
        var value = rate
        let size = UInt32(MemoryLayout<Double>.size)
        guard AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr else {
            return
        }
        for _ in 0..<100 where self.rate(device) != rate { usleep(20_000) }
    }

    // MARK: - Properties

    private func deviceIDs() -> [AudioDeviceID] {
        array(AudioObjectID(kAudioObjectSystemObject), Self.address(kAudioHardwarePropertyDevices))
    }

    private func isUsable(_ device: AudioDeviceID) -> Bool {
        let streams: [AudioStreamID] = array(
            device, Self.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput))
        let isHidden: UInt32 = value(device, kAudioDevicePropertyIsHidden, 0) ?? 0
        // macOS makes private devices with this prefix for audio engines.
        let isPrivate = string(device, kAudioDevicePropertyDeviceUID)?
            .hasPrefix("CADefaultDeviceAggregate") ?? true
        return !streams.isEmpty && isHidden == 0 && !isPrivate && isAlive(device)
    }

    private func isAlive(_ device: AudioDeviceID) -> Bool {
        (value(device, kAudioDevicePropertyDeviceIsAlive, UInt32(0)) ?? 0) != 0
    }

    private static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func value<T: BitwiseCopyable>(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T
    ) -> T? {
        var address = Self.address(selector)
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr
            ? result : nil
    }

    private func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = Self.address(selector)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr else {
            return nil
        }
        return result?.takeRetainedValue() as String?
    }

    private func array<T: BitwiseCopyable>(
        _ object: AudioObjectID, _ address: AudioObjectPropertyAddress
    ) -> [T] {
        var address = address
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0
        else { return [] }
        return [T](unsafeUninitializedCapacity: Int(size) / MemoryLayout<T>.stride) { buffer, count in
            let status = AudioObjectGetPropertyData(
                object, &address, 0, nil, &size, buffer.baseAddress!)
            count = status == noErr ? Int(size) / MemoryLayout<T>.stride : 0
        }
    }
}
