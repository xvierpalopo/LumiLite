import AppKit
import LumiLiteCore

/// Lightweight pure-AppKit snap target indicator shown along the target screen edge during drag.
@MainActor
public final class EdgeSnapIndicatorWindow {
    private let panel: NSPanel
    private let pillView: NSView
    private var lastFrame: CGRect = .zero

    public init() {
        let initial = NSRect(x: 0, y: 0, width: 120, height: 6)
        let panel = NSPanel(
            contentRect: initial,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false

        let pill = NSView(frame: NSRect(origin: .zero, size: initial.size))
        pill.wantsLayer = true
        pill.autoresizingMask = [.width, .height]
        pill.layer?.cornerRadius = 3
        pill.layer?.borderWidth = 1.0
        panel.contentView = pill

        self.panel = panel
        self.pillView = pill
    }

    public func show(snapResult: NotchEdgeSnapResult, accentColor: NSColor) {
        let target = snapResult.indicatorFrame
        pillView.layer?.backgroundColor = accentColor.withAlphaComponent(0.32).cgColor
        pillView.layer?.borderColor = accentColor.withAlphaComponent(0.90).cgColor

        if !panel.isVisible {
            panel.setFrame(target, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
            lastFrame = target
        } else if lastFrame != target {
            lastFrame = target
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
            }
        }
    }

    public func hide() {
        lastFrame = .zero
        if panel.isVisible {
            panel.orderOut(nil)
        }
    }
}
