import Foundation
import IOKit.ps
import Observation

@MainActor
@Observable
public final class BatteryMonitor {
    public private(set) var state = BatteryState()
    public var onPowerStateChanged: ((BatteryState) -> Void)?
    public var onLowBattery: ((BatteryState) -> Void)?

    private var runLoopSource: CFRunLoopSource?
    private var isStarted = false
    private var hasCompletedInitialRead = false
    private var hasNotifiedLowBattery = false

    public init() {}

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { rawContext in
            guard let rawContext else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(rawContext).takeUnretainedValue()
            Task { @MainActor in
                monitor.refresh(emitPowerEvent: true)
            }
        }

        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        refresh(emitPowerEvent: false)
        hasCompletedInitialRead = true
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
    }

    public func refresh(emitPowerEvent: Bool) {
        let next = Self.readBatteryState()
        let previous = state
        state = next

        if emitPowerEvent && hasCompletedInitialRead {
            if previous.isPluggedIn != next.isPluggedIn || previous.isCharging != next.isCharging {
                if next.isPluggedIn || next.isCharging {
                    hasNotifiedLowBattery = false
                }
                onPowerStateChanged?(next)
            }
            if next.hasBattery && !next.isPluggedIn && !next.isCharging && next.percentage <= 20 && !hasNotifiedLowBattery {
                hasNotifiedLowBattery = true
                onLowBattery?(next)
            } else if next.percentage > 20 {
                hasNotifiedLowBattery = false
            }
        }
    }

    private static func readBatteryState() -> BatteryState {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            return BatteryState(
                percentage: 100,
                isCharging: false,
                isPluggedIn: true,
                isCharged: true,
                timeRemainingMinutes: nil,
                hasBattery: false
            )
        }

        for item in list {
            // IOPSGetPowerSourceDescription follows the CoreFoundation Get rule: unretained.
            guard let desc = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            let currentCapacity = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 0
            let maxCapacity = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
            let percentage = maxCapacity > 0 ? Int((Double(currentCapacity) / Double(maxCapacity) * 100.0).rounded()) : currentCapacity
            let isCharging = desc[kIOPSIsChargingKey as String] as? Bool ?? false
            let isCharged = desc[kIOPSIsChargedKey as String] as? Bool ?? false
            let powerSourceState = desc[kIOPSPowerSourceStateKey as String] as? String
            let isPluggedIn = (powerSourceState == kIOPSACPowerValue as String) || isCharging

            let rawTime: Int?
            if isCharging {
                rawTime = desc[kIOPSTimeToFullChargeKey as String] as? Int
            } else {
                rawTime = desc[kIOPSTimeToEmptyKey as String] as? Int
            }
            let validTime = (rawTime ?? -1) > 0 ? rawTime : nil

            return BatteryState(
                percentage: percentage,
                isCharging: isCharging,
                isPluggedIn: isPluggedIn,
                isCharged: isCharged,
                timeRemainingMinutes: validTime,
                hasBattery: true
            )
        }

        return BatteryState(
            percentage: 100,
            isCharging: false,
            isPluggedIn: true,
            isCharged: true,
            timeRemainingMinutes: nil,
            hasBattery: false
        )
    }
}
