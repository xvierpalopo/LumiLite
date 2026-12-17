import AVFoundation
import CoreAudio
import Foundation

/// One CoreAudio device. `uid` is stable across reboots and replugging, so Settings stores it
/// (`LumiSettings.callMicId` / `callSpeakerId`, "" = System default).
public struct AudioDevice: Identifiable, Equatable, Sendable {
    public let uid: String
    public let name: String
    public var id: String { uid }

    public init(uid: String, name: String) {
        self.uid = uid
        self.name = name
    }
}

public enum AudioDeviceDirection: Sendable {
    case input, output

    fileprivate var scope: AudioObjectPropertyScope {
        self == .input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
    }
}

/// Settings › Calls choice resolved against the devices that exist right now.
public enum CallDeviceSelection: Equatable, Sendable {
    case systemDefault
    case device(AudioDevice)
    /// Saved device is unplugged: the call falls back to the system default ("Chosen device not found").
    case missing(uid: String)

    public static func resolve(savedUID: String, in devices: [AudioDevice]) -> CallDeviceSelection {
        guard !savedUID.isEmpty else { return .systemDefault }
        if let device = devices.first(where: { $0.uid == savedUID }) { return .device(device) }
        return .missing(uid: savedUID)
    }

    /// Name handed to the WebRTC engine, which matches it against `enumerateDevices()` labels
    /// (WebKit device ids change per call, labels don't). nil = system default.
    public var engineLabel: String? {
        if case .device(let device) = self { return device.name }
        return nil
    }
}

/// Microphone permission as Settings › Calls shows it ("Show device names").
public enum MicrophoneAccess: Equatable, Sendable {
    case granted, notAsked, denied

    public static var current: MicrophoneAccess {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }
}

/// CoreAudio device list. No polling: callers read it on demand and may observe changes with
/// `startObserving`, which registers one HAL listener until `stopObserving`.
@MainActor
public final class AudioDeviceCatalog {
    public private(set) var inputs: [AudioDevice] = []
    public private(set) var outputs: [AudioDevice] = []
    public var onChange: (() -> Void)?

    private var listener: AudioObjectPropertyListenerBlock?
    private static var devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    public init() {}

    public func refresh() {
        inputs = Self.devices(.input)
        outputs = Self.devices(.output)
    }

    public func startObserving() {
        guard listener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.refresh()
                self?.onChange?()
            }
        }
        listener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.devicesAddress, DispatchQueue.main, block)
    }

    public func stopObserving() {
        guard let listener else { return }
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.devicesAddress, DispatchQueue.main, listener)
        self.listener = nil
    }

    /// UID → device name, read straight from the HAL (used when a call starts).
    public nonisolated static func name(forUID uid: String, direction: AudioDeviceDirection) -> String? {
        guard !uid.isEmpty else { return nil }
        return devices(direction).first { $0.uid == uid }?.name
    }

    public nonisolated static func devices(_ direction: AudioDeviceDirection) -> [AudioDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id -> AudioDevice? in
            guard hasStreams(id, direction.scope),
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return AudioDevice(uid: uid, name: name)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private nonisolated static func hasStreams(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private nonisolated static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        let text = value.takeRetainedValue() as String
        return text.isEmpty ? nil : text
    }
}
