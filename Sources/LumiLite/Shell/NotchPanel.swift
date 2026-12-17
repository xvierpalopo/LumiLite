import AppKit
import LumiLiteCore
import SwiftUI

public final class NotchPanel: NSPanel {
    public var onEscapePressed: (() -> Void)?
    public var onArrowKey: ((Int) -> Void)?

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        // Sit strictly above the macOS menu bar (.statusBar = 25) while staying below .popUpMenu (101)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        canHide = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = false
        isReleasedWhenClosed = false
        displaysWhenScreenProfileChanges = true
    }

    public func applyFullscreenBehavior(hideInFullscreen: Bool) {
        let desired = NotchGeometryEngine.panelCollectionBehavior(hideInFullscreen: hideInFullscreen)
        if collectionBehavior != desired {
            collectionBehavior = desired
        }
    }

    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Prevent AppKit from pushing the notch-docked panel down to visibleFrame.maxY.
        frameRect
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    public override func keyDown(with event: NSEvent) {
        let isEditingText = firstResponder is NSTextView || firstResponder is NSText

        // Escape key (only when not editing text)
        if event.keyCode == 53, !isEditingText {
            onEscapePressed?()
            return
        }

        // ArrowLeft (123) / ArrowRight (124) when not typing inside a text field
        if !isEditingText {
            if event.keyCode == 123 {
                onArrowKey?(-1)
                return
            } else if event.keyCode == 124 {
                onArrowKey?(1)
                return
            }
        }
        super.keyDown(with: event)
    }
}

public final class NotchHostingView<Content: View>: NSHostingView<Content> {
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
