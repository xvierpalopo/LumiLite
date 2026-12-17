import AppKit
import LumiLiteCore
import Observation
import SwiftUI

/// A note popped out to the desktop. Becomes key so the text can be edited; never activates a render loop.
final class FloatingNotePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns one `NSPanel` per floating note. Reacts to `NotesStore` through Observation callbacks
/// (re-armed after every change) and to window move/resize/close notifications: no timers,
/// no cursor polling. Text edits in a panel go through the same store as the notch tab.
@MainActor
final class FloatingNotesController: NSObject, NSWindowDelegate {
    static let shared = FloatingNotesController()

    private weak var viewModel: NotchViewModel?
    private var panels: [UUID: FloatingNotePanel] = [:]
    private var pendingFrameSaves: [UUID: DispatchWorkItem] = [:]
    private static let frameSaveDebounceInterval: TimeInterval = 0.25

    func attach(viewModel: NotchViewModel) {
        self.viewModel = viewModel
        sync()
    }

    func bringToFront(_ id: UUID) {
        guard let panel = panels[id] else {
            viewModel?.notesStore.setFloating(id: id, true)
            return
        }
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    // MARK: Sync with store

    private func sync() {
        guard let store = viewModel?.notesStore else { return }
        let floating = withObservationTracking {
            store.floatingNotes.map { ($0.id, $0.keepOnTop) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.sync() }
        }
        let wanted = Dictionary(floating, uniquingKeysWith: { a, _ in a })

        for (id, panel) in panels where wanted[id] == nil {
            pendingFrameSaves[id]?.cancel()
            pendingFrameSaves[id] = nil
            panels[id] = nil
            panel.delegate = nil
            panel.contentView = nil
            panel.close()
        }
        for (id, keepOnTop) in wanted {
            let panel = panels[id] ?? makePanel(for: id)
            applyLevel(panel, keepOnTop: keepOnTop)
        }
    }

    private func makePanel(for id: UUID) -> FloatingNotePanel {
        let frame = initialFrame(for: id)
        let panel = FloatingNotePanel(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.minSize = NSSize(width: FloatingNoteFrame.minWidth, height: FloatingNoteFrame.minHeight)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
        panel.delegate = self
        if let viewModel {
            let host = NSHostingView(rootView: FloatingNoteView(viewModel: viewModel, noteID: id))
            host.wantsLayer = true
            host.layer?.cornerRadius = 14
            host.layer?.masksToBounds = true
            panel.contentView = host
        }
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        panels[id] = panel
        return panel
    }

    private func applyLevel(_ panel: FloatingNotePanel, keepOnTop: Bool) {
        panel.isFloatingPanel = keepOnTop
        panel.level = keepOnTop ? .floating : .normal
    }

    private func initialFrame(for id: UUID) -> NSRect {
        if let saved = viewModel?.notesStore.note(id: id)?.floatingFrame {
            let rect = NSRect(x: saved.x, y: saved.y, width: saved.width, height: saved.height)
            // Keep it reachable if the screen it lived on is gone.
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) { return rect }
        }
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let cascade = CGFloat(panels.count) * 24
        let size = FloatingNoteFrame.defaultSize
        return NSRect(
            x: visible.maxX - size.width - 24 - cascade,
            y: visible.maxY - size.height - 24 - cascade,
            width: size.width,
            height: size.height
        )
    }

    // MARK: NSWindowDelegate (event driven persistence)

    private func noteID(of notification: Notification) -> (UUID, NSWindow)? {
        guard let window = notification.object as? NSWindow,
              let raw = window.identifier?.rawValue, let id = UUID(uuidString: raw) else { return nil }
        return (id, window)
    }

    nonisolated func windowDidMove(_ notification: Notification) {
        MainActor.assumeIsolated { scheduleDebouncedFrameSave(notification) }
    }

    nonisolated func windowDidEndLiveResize(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let (id, window) = noteID(of: notification) else { return }
            pendingFrameSaves[id]?.cancel()
            pendingFrameSaves[id] = nil
            persistFrame(for: id, window: window)
        }
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let (id, window) = noteID(of: notification) else { return }
            if let pending = pendingFrameSaves.removeValue(forKey: id) {
                pending.cancel()
                persistFrame(for: id, window: window)
            }
            window.delegate = nil
            window.contentView = nil
            guard panels[id] != nil else { return }
            panels[id] = nil
            // Closing the window puts the note back in the notch.
            viewModel?.notesStore.setFloating(id: id, false)
        }
    }

    private func scheduleDebouncedFrameSave(_ notification: Notification) {
        guard let (id, window) = noteID(of: notification) else { return }
        pendingFrameSaves[id]?.cancel()
        let work = DispatchWorkItem { [weak self, weak window] in
            Task { @MainActor [weak self, weak window] in
                guard let self, let window else { return }
                self.pendingFrameSaves[id] = nil
                self.persistFrame(for: id, window: window)
            }
        }
        pendingFrameSaves[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.frameSaveDebounceInterval, execute: work)
    }

    private func persistFrame(for id: UUID, window: NSWindow) {
        let f = window.frame
        viewModel?.notesStore.updateFloatingFrame(id: id, FloatingNoteFrame(x: f.origin.x, y: f.origin.y, width: f.width, height: f.height))
    }
}
