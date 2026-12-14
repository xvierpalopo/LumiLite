import AudioToolbox
import CoreAudio
import Foundation
import Observation

@MainActor
@Observable
public final class VolumeMonitor {
    public private(set) var state = VolumeState()
    public var onVolumeEvent: ((VolumeState) -> Void)?

    private var isStarted = false
    private var hasCompletedInitialRead = false
    private var currentOutputDeviceID: AudioObjectID = kAudioObjectUnknown
    private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var deviceListenerRegistrations: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    public init() {}

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        var defaultDeviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.rebindDefaultOutputDevice(emitEvent: false)
            }
        }
        defaultDeviceListenerBlock = block

        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultDeviceAddress,
            DispatchQueue.main,
            block
        )

        rebindDefaultOutputDevice(emitEvent: false)
        hasCompletedInitialRead = true
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false

        removeDeviceListeners()

        if let block = defaultDeviceListenerBlock {
            var defaultDeviceAddress = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &defaultDeviceAddress,
                DispatchQueue.main,
                block
            )
            defaultDeviceListenerBlock = nil
        }
        currentOutputDeviceID = kAudioObjectUnknown
    }

    private func rebindDefaultOutputDevice(emitEvent: Bool) {
        removeDeviceListeners()

        let deviceID = Self.fetchDefaultOutputDeviceID()
        currentOutputDeviceID = deviceID
        guard deviceID != kAudioObjectUnknown else {
            updateState(VolumeState(level: 0, isMuted: true, deviceName: "No Output"), emitEvent: emitEvent)
            return
        }

        let candidateAddresses: [AudioObjectPropertyAddress] = [
            AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: 1
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: 1
            )
        ]

        for var address in candidateAddresses {
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.refreshCurrentDevice(emitEvent: true)
                }
            }
            let status = AudioObjectAddPropertyListenerBlock(deviceID, &address, DispatchQueue.main, listener)
            if status == noErr {
                deviceListenerRegistrations.append((deviceID, address, listener))
            }
        }

        refreshCurrentDevice(emitEvent: emitEvent)
    }

    private func removeDeviceListeners() {
        for (deviceID, var address, block) in deviceListenerRegistrations {
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, DispatchQueue.main, block)
        }
        deviceListenerRegistrations.removeAll()
    }

    private func refreshCurrentDevice(emitEvent: Bool) {
        guard currentOutputDeviceID != kAudioObjectUnknown else { return }
        let level = Self.readVolume(deviceID: currentOutputDeviceID)
        let isMuted = Self.readMute(deviceID: currentOutputDeviceID)
        let name = Self.readDeviceName(deviceID: currentOutputDeviceID)
        let next = VolumeState(level: level, isMuted: isMuted, deviceName: name)
        updateState(next, emitEvent: emitEvent)
    }

    private func updateState(_ next: VolumeState, emitEvent: Bool) {
        let changed = next != state
        state = next
        if emitEvent && hasCompletedInitialRead && changed {
            onVolumeEvent?(next)
        }
    }

    private static func fetchDefaultOutputDeviceID() -> AudioObjectID {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : kAudioObjectUnknown
    }

    private static func readVolume(deviceID: AudioObjectID) -> Float {
        var virtualAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &virtualAddress) {
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &virtualAddress, 0, nil, &size, &value) == noErr {
                return min(max(value, 0), 1)
            }
        }

        var mainAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &mainAddress) {
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &mainAddress, 0, nil, &size, &value) == noErr {
                return min(max(value, 0), 1)
            }
        }

        var channelValues: [Float32] = []
        for channel: UInt32 in [1, 2] {
            var chAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: channel
            )
            if AudioObjectHasProperty(deviceID, &chAddress) {
                var value: Float32 = 0
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(deviceID, &chAddress, 0, nil, &size, &value) == noErr {
                    channelValues.append(value)
                }
            }
        }
        if !channelValues.isEmpty {
            let avg = channelValues.reduce(0, +) / Float32(channelValues.count)
            return min(max(avg, 0), 1)
        }
        return 0
    }

    private static func readMute(deviceID: AudioObjectID) -> Bool {
        for element: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: element
            )
            if AudioObjectHasProperty(deviceID, &address) {
                var muted: UInt32 = 0
                var size = UInt32(MemoryLayout<UInt32>.size)
                if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted) == noErr {
                    return muted != 0
                }
            }
        }
        return false
    }

    private static func readDeviceName(deviceID: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfName)
        if status == noErr, let name = cfName?.takeUnretainedValue() as String? {
            return name
        }
        return "Output"
    }
}
