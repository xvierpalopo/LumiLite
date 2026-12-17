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

/// CoreAudio device list. Queries run off the main actor on a dedicated serial queue;
/// `startObserving` registers one HAL listener, deduplicates bursts, and cleans up in `deinit`.
@MainActor
public final class AudioDeviceCatalog {
    public private(set) var inputs: [AudioDevice] = []
    public private(set) var outputs: [AudioDevice] = []
    public var onChange: (() -> Void)?

    private final class ListenerBox: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.lumilite.audio.devicecatalog", qos: .userInitiated)
        private let lock = NSLock()
        private var block: AudioObjectPropertyListenerBlock?
        private var pendingWork: DispatchWorkItem?
        private var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        func start(onBurst: @escaping @Sendable () -> Void) {
            lock.lock()
            guard block == nil else {
                lock.unlock()
                return
            }
            let listenerBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.scheduleCoalesced(onBurst)
            }
            block = listenerBlock
            var addr = address
            lock.unlock()
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue, listenerBlock)
        }

        private func scheduleCoalesced(_ onBurst: @escaping @Sendable () -> Void) {
            lock.lock()
            pendingWork?.cancel()
            let item = DispatchWorkItem { onBurst() }
            pendingWork = item
            lock.unlock()
            queue.asyncAfter(deadline: .now() + 0.15, execute: item)
        }

        func stop() {
            lock.lock()
            pendingWork?.cancel()
            pendingWork = nil
            let existing = block
            block = nil
            var addr = address
            lock.unlock()
            if let existing {
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue, existing)
            }
        }

        deinit {
            stop()
        }
    }

    private let listenerBox = ListenerBox()
    private var refreshGeneration: UInt64 = 0

    public init() {}

    deinit {
        listenerBox.stop()
    }

    /// Queries CoreAudio off `MainActor` and publishes changes back on `MainActor`.
    public func refresh() {
        refreshGeneration &+= 1
        let gen = refreshGeneration
        listenerBox.queue.async { [weak self] in
            let newInputs = Self.devices(.input)
            let newOutputs = Self.devices(.output)
            Task { @MainActor [weak self] in
                guard let self, gen == self.refreshGeneration else { return }
                let changed = self.inputs != newInputs || self.outputs != newOutputs
                self.inputs = newInputs
                self.outputs = newOutputs
                if changed {
                    self.onChange?()
                }
            }
        }
    }

    /// Async variant for callers that want to await completion of the off-main-actor HAL query.
    public func refreshAsync() async {
        refreshGeneration &+= 1
        let gen = refreshGeneration
        let (newInputs, newOutputs) = await withCheckedContinuation { cont in
            listenerBox.queue.async {
                cont.resume(returning: (Self.devices(.input), Self.devices(.output)))
            }
        }
        guard gen == refreshGeneration else { return }
        let changed = inputs != newInputs || outputs != newOutputs
        inputs = newInputs
        outputs = newOutputs
        if changed {
            onChange?()
        }
    }

    public func startObserving() {
        listenerBox.start { [weak self] in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    public func stopObserving() {
        listenerBox.stop()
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
