import AppKit
import LumiLiteCore
import SwiftUI

/// Place as `.background` of a horizontal `ScrollView`: vertical wheel events over its frame are re-emitted as
/// horizontal ones (Lumi dock behaviour). Event-driven local monitor, installed only while the view is in a window.
struct HorizontalWheelBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> WheelBridgeView { WheelBridgeView() }
    func updateNSView(_ nsView: WheelBridgeView, context: Context) {}
    static func dismantleNSView(_ nsView: WheelBridgeView, coordinator: ()) { nsView.removeMonitor() }
}

final class WheelBridgeView: NSView {
    private final class MonitorBox: @unchecked Sendable {
        let token: Any
        init(_ token: Any) { self.token = token }
    }

    nonisolated(unsafe) private var monitorBox: MonitorBox?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeMonitor()
        guard window != nil else { return }
        if let token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            self?.convert(event) ?? event
        }) {
            monitorBox = MonitorBox(token)
        }
    }

    func removeMonitor() {
        if let box = monitorBox {
            NSEvent.removeMonitor(box.token)
            monitorBox = nil
        }
    }

    private func convert(_ event: NSEvent) -> NSEvent {
        guard let window, event.window === window else { return event }
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local),
              DockWheelMapping.horizontalDelta(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY)) != nil,
              let cg = event.cgEvent?.copy() else { return event }
        cg.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: cg.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: cg.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))
        cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: cg.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
        cg.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
        cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        cg.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        return NSEvent(cgEvent: cg) ?? event
    }

    deinit {
        guard let box = monitorBox else { return }
        monitorBox = nil
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                NSEvent.removeMonitor(box.token)
            }
        } else {
            DispatchQueue.main.async {
                NSEvent.removeMonitor(box.token)
            }
        }
    }
}
