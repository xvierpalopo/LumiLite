import AppKit
import Foundation

/// Event-driven Caps Lock monitor using NSEvent flagsChanged monitors (zero polling).
@MainActor
public final class LockKeyMonitor {
    public var onCapsLockChanged: ((Bool) -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastCapsLockState: Bool = NSEvent.modifierFlags.contains(.capsLock)
    private var isStarted = false

    public init() {}

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        lastCapsLockState = NSEvent.modifierFlags.contains(.capsLock)

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let isOn = event.modifierFlags.contains(.capsLock)
            Task { @MainActor [weak self] in
                self?.handleFlags(capsLockOn: isOn)
            }
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let isOn = event.modifierFlags.contains(.capsLock)
            Task { @MainActor [weak self] in
                self?.handleFlags(capsLockOn: isOn)
            }
            return event
        }
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func handleFlags(capsLockOn: Bool) {
        guard capsLockOn != lastCapsLockState else { return }
        lastCapsLockState = capsLockOn
        onCapsLockChanged?(capsLockOn)
    }
}
