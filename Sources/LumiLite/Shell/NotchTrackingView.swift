import AppKit
import LumiLiteCore

/// Event-driven NSTrackingArea + NSDraggingDestination + click-through hitTest container.
/// Strictly zero cursor polling:
/// - `hitTest(_:)` returns `nil` outside `activeCapsuleRect` so transparent canvas areas
///   pass clicks straight through to the macOS menu bar and apps behind it.
/// - `NSTrackingArea` is scoped strictly to `activeCapsuleRect` so hovering outside the
///   active capsule on the fixed canvas never triggers peek or eye tracking.
/// - `NSDraggingDestination` scopes Finder file drag-in to `activeCapsuleRect`.
public final class NotchTrackingView: NSView {
    public var onHoverChanged: ((Bool) -> Void)?
    public var onMouseMovedNormalized: ((CGPoint) -> Void)?
    public var onMouseMovedInside: (() -> Void)?
    public var onDirectClick: (() -> Void)?
    public var onDragBegan: ((CGPoint) -> Void)?
    public var onDragChanged: ((CGPoint) -> Void)?
    public var onDragEnded: ((CGPoint) -> Void)?
    public var onResetPositionRequested: (() -> Void)?
    public var resetPositionMenuTitle: String = "Reset position to Notch"
    public var shouldAcceptExternalFileDrop: (() -> Bool)?
    public var onFileDragEntered: (() -> Void)?
    public var onFileDragExited: (() -> Void)?
    public var onFilesDropped: (([URL]) -> Bool)?

    public var isCursorEyeTrackingEnabled: Bool = false
    public var handlesDirectClickAndDrag: Bool = true
    public var dockEdge: NotchDockEdge = .top {
        didSet {
            if dockEdge != oldValue {
                updateTrackingAreas()
            }
        }
    }

    public var activeCapsuleRect: CGRect = .zero {
        didSet {
            guard abs(activeCapsuleRect.minX - oldValue.minX) > 0.5
                || abs(activeCapsuleRect.minY - oldValue.minY) > 0.5
                || abs(activeCapsuleRect.width - oldValue.width) > 0.5
                || abs(activeCapsuleRect.height - oldValue.height) > 0.5 else {
                return
            }
            updateTrackingAreas()
        }
    }

    public func setActiveCapsuleRect(_ rect: CGRect, forceTrackingUpdate: Bool = false) {
        let changed = abs(rect.minX - activeCapsuleRect.minX) > 0.5
            || abs(rect.minY - activeCapsuleRect.minY) > 0.5
            || abs(rect.width - activeCapsuleRect.width) > 0.5
            || abs(rect.height - activeCapsuleRect.height) > 0.5
        activeCapsuleRect = rect
        if forceTrackingUpdate && !changed {
            updateTrackingAreas()
        }
    }

    private final class CapsuleTrackingHostView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }

    private let capsuleTrackingHost = CapsuleTrackingHostView(frame: .zero)
    private var trackingArea: NSTrackingArea?
    private var isPointerInside = false
    private var isDraggingFiles = false
    private var pointerTracker = NotchPointerInteractionTracker()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        capsuleTrackingHost.wantsLayer = false
        addSubview(capsuleTrackingHost)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - First Click & Click-Through Outside Active Capsule

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let targetRect = activeCapsuleRect.isEmpty ? bounds : activeCapsuleRect
        guard NotchGeometryEngine.isPointInsideHitbox(local, rect: targetRect, dockEdge: dockEdge) else {
            return nil
        }
        if handlesDirectClickAndDrag {
            return self
        }
        return super.hitTest(point)
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard handlesDirectClickAndDrag else { return super.menu(for: event) }
        let menu = NSMenu()
        let item = NSMenuItem(
            title: resetPositionMenuTitle,
            action: #selector(handleResetPositionMenuItem),
            keyEquivalent: ""
        )
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func handleResetPositionMenuItem() {
        onResetPositionRequested?()
    }

    public override func mouseDown(with event: NSEvent) {
        guard handlesDirectClickAndDrag else {
            super.mouseDown(with: event)
            return
        }
        _ = pointerTracker.handleMouseDown(at: NSEvent.mouseLocation)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard handlesDirectClickAndDrag else {
            super.mouseDragged(with: event)
            return
        }
        switch pointerTracker.handleMouseDragged(to: NSEvent.mouseLocation) {
        case .beginDrag(let start, let current):
            onDragBegan?(start)
            onDragChanged?(current)
        case .updateDrag(let current):
            onDragChanged?(current)
        case .none, .endDrag, .directExpandClick:
            break
        }
    }

    public override func mouseUp(with event: NSEvent) {
        guard handlesDirectClickAndDrag else {
            super.mouseUp(with: event)
            return
        }
        switch pointerTracker.handleMouseUp(at: NSEvent.mouseLocation) {
        case .directExpandClick:
            onDirectClick?()
        case .endDrag(let end):
            onDragEnded?(end)
        case .none, .beginDrag, .updateDrag:
            break
        }
    }

    // MARK: - Scoped NSTrackingArea & Point-in-Time Hitbox Check

    public func isCursorInsideActiveCapsule() -> Bool {
        let targetRect = activeCapsuleRect.isEmpty ? bounds : activeCapsuleRect
        return isCursorInside(rect: targetRect)
    }

    private func isCursorInside(rect: CGRect) -> Bool {
        guard let window, window.isVisible, !rect.isEmpty else { return false }
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let localPoint = convert(windowPoint, from: nil)
        return NotchGeometryEngine.isPointInsideHitbox(localPoint, rect: rect, dockEdge: dockEdge)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTrackingAreas()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            capsuleTrackingHost.removeTrackingArea(existing)
            removeTrackingArea(existing)
            trackingArea = nil
        }
        for stray in capsuleTrackingHost.trackingAreas {
            capsuleTrackingHost.removeTrackingArea(stray)
        }

        let targetRect = activeCapsuleRect.isEmpty ? bounds : activeCapsuleRect
        capsuleTrackingHost.frame = targetRect

        let insideNow = isCursorInside(rect: targetRect)
        var options: NSTrackingArea.Options = [
            .mouseEnteredAndExited,
            .mouseMoved,
            .activeAlways,
            .inVisibleRect
        ]
        if insideNow {
            options.insert(.assumeInside)
        }

        let area = NSTrackingArea(
            rect: .zero,
            options: options,
            owner: self,
            userInfo: nil
        )
        capsuleTrackingHost.addTrackingArea(area)
        trackingArea = area

        if isPointerInside && !insideNow {
            isPointerInside = false
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isPointerInside else { return }
                self.onMouseMovedNormalized?(.zero)
                self.onHoverChanged?(false)
            }
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isPointerInside = true
        onHoverChanged?(true)
        emitNormalizedCursor(from: event)
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isPointerInside = false
        onMouseMovedNormalized?(.zero)
        onHoverChanged?(false)
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let targetRect = activeCapsuleRect.isEmpty ? bounds : activeCapsuleRect
        let local = convert(event.locationInWindow, from: nil)
        guard NotchGeometryEngine.isPointInsideHitbox(local, rect: targetRect, dockEdge: dockEdge) else { return }

        isPointerInside = true
        onMouseMovedInside?()
        emitNormalizedCursor(from: event)
    }

    private func emitNormalizedCursor(from event: NSEvent) {
        let targetRect = activeCapsuleRect.isEmpty ? bounds : activeCapsuleRect
        guard isCursorEyeTrackingEnabled, targetRect.width > 1, targetRect.height > 1 else { return }
        let local = convert(event.locationInWindow, from: nil)
        let nx = max(-1, min(1, (((local.x - targetRect.minX) / targetRect.width) - 0.5) * 2.0))
        // AppKit y=0 is bottom; invert so -1 is up and +1 is down.
        let ny = max(-1, min(1, (0.5 - ((local.y - targetRect.minY) / targetRect.height)) * 2.0))
        onMouseMovedNormalized?(CGPoint(x: nx, y: ny))
    }

    // MARK: - NSDraggingDestination (.fileURL from Finder)

    private func isDragPointNearCapsule(_ sender: NSDraggingInfo) -> Bool {
        let local = convert(sender.draggingLocation, from: nil)
        let targetRect = activeCapsuleRect.isEmpty ? bounds : activeCapsuleRect
        return targetRect.insetBy(dx: -18, dy: -18).contains(local)
    }

    private func isExternalFileDrag(_ sender: NSDraggingInfo) -> Bool {
        // Ignore internal drags (e.g. dragging a tile out of File Shelf) so the drop overlay never covers Shelf.
        guard sender.draggingSource == nil else { return false }
        guard shouldAcceptExternalFileDrop?() ?? true else { return false }
        return hasFileURLs(in: sender.draggingPasteboard)
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard isExternalFileDrag(sender) else { return [] }
        if isDragPointNearCapsule(sender) {
            isDraggingFiles = true
            onFileDragEntered?()
            return .copy
        }
        return []
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard isExternalFileDrag(sender) else {
            if isDraggingFiles {
                isDraggingFiles = false
                onFileDragExited?()
            }
            return []
        }
        let near = isDragPointNearCapsule(sender)
        if near && !isDraggingFiles {
            isDraggingFiles = true
            onFileDragEntered?()
        } else if !near && isDraggingFiles {
            isDraggingFiles = false
            onFileDragExited?()
        }
        return near ? .copy : []
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        guard isDraggingFiles else { return }
        isDraggingFiles = false
        onFileDragExited?()
    }

    public override func draggingEnded(_ sender: NSDraggingInfo) {
        if isDraggingFiles {
            isDraggingFiles = false
            onFileDragExited?()
        }
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let wasDragging = isDraggingFiles
        isDraggingFiles = false
        guard isExternalFileDrag(sender) else { return false }
        guard wasDragging || isDragPointNearCapsule(sender) else { return false }
        let urls = extractFileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else {
            onFileDragExited?()
            return false
        }
        return onFilesDropped?(urls) ?? false
    }

    private func hasFileURLs(in pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    private func extractFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}
