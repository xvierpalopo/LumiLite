import AppKit
import LumiLiteCore
import SwiftUI

@MainActor
public final class NotchWindowController {
    private let viewModel: NotchViewModel
    private let panel: NotchPanel
    private let trackingView: NotchTrackingView
    private let hostingView: NSHostingView<NotchRootView>

    private var currentCanvasSize: CGSize = .zero
    private var currentCanvasAnchor: NotchCanvasVerticalAnchor = .top
    private var lastAppliedScale: Double = 1.0
    private var lastAppliedMonitor: Int = 0
    private var lastAppliedScreenID: CGDirectDisplayID? = nil
    private var lastAppliedPosX: Double = 0
    private var lastAppliedPosY: Double = 0
    private var lastAppliedPosBottom: Bool = false
    private var lastAppliedPosSide: Int = 0

    private var hoverStateMachine = NotchHoverStateMachine()
    private var hoverDwellWorkItem: DispatchWorkItem?
    private var autoCollapseWorkItem: DispatchWorkItem?
    private var spaceReassertWorkItem: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var appActivateObserver: NSObjectProtocol?
    private var resignKeyObserver: NSObjectProtocol?
    private var outsideClickMonitor: Any?
    private var localKeyMonitor: Any?

    public init(viewModel: NotchViewModel) {
        self.viewModel = viewModel

        let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: viewModel.settings.monitor)
        let metrics = NotchHardwareMetrics.from(screen: screen)
        viewModel.hardwareMetrics = metrics

        if let screen {
            viewModel.currentScreenWidth = screen.frame.width
            viewModel.currentScreenHeight = screen.frame.height
        }

        let initialFrame: NSRect
        if let screen {
            initialFrame = NotchGeometryEngine.fixedCanvasFrame(
                metrics: metrics,
                settings: viewModel.effectiveSettingsForGeometry,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
            currentCanvasAnchor = NotchGeometryEngine.canvasVerticalAnchor(
                for: viewModel.effectiveSettingsForGeometry,
                screenHeight: screen.frame.height
            )
        } else {
            let size = NotchGeometryEngine.fixedCanvasSize(metrics: metrics, settings: viewModel.effectiveSettingsForGeometry)
            initialFrame = NSRect(x: 400, y: 400, width: size.width, height: size.height)
            currentCanvasAnchor = .top
        }
        currentCanvasSize = initialFrame.size
        viewModel.canvasVerticalAnchor = currentCanvasAnchor

        self.panel = NotchPanel(contentRect: initialFrame)
        self.trackingView = NotchTrackingView(frame: NSRect(origin: .zero, size: initialFrame.size))
        self.hostingView = NSHostingView(rootView: NotchRootView(viewModel: viewModel))

        setupHierarchy()
        bindCallbacks()
        panel.applyFullscreenBehavior(hideInFullscreen: viewModel.settings.hideInFullscreen)
        syncHitArea()
    }

    public func show() {
        clampStoredPositionForCurrentScreen()
        updateFixedCanvasFrame(force: true)
        panel.orderFrontRegardless()
    }

    public func close() {
        cancelHoverTimers()
        hoverStateMachine.reset()
        spaceReassertWorkItem?.cancel()
        spaceReassertWorkItem = nil
        removeExpandedEventMonitors()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
        if let appActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appActivateObserver)
            self.appActivateObserver = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        panel.orderOut(nil)
    }

    public func toggleExpanded() {
        if viewModel.isExpanded {
            collapseNotch(force: true)
        } else {
            expandNotch()
        }
    }

    public func expandNotch(toPage page: LumiPage? = nil) {
        cancelHoverTimers()
        hoverStateMachine.cancelPendingTimers()

        if let page {
            viewModel.selectPage(page, playSound: false)
        }

        // Fixed-canvas NSPanel is already sized to hold the expanded card;
        // NEVER call panel.setFrame here so SwiftUI runs 120 FPS ProMotion symmetrically.
        viewModel.setExpanded(true)
        syncHitArea(forceTrackingUpdate: true)

        panel.makeKey()
        installExpandedEventMonitors()
        updateCursorTrackingState()
    }

    public func collapseNotch(force: Bool = false) {
        guard viewModel.isExpanded else { return }
        if !force && viewModel.settings.keepOpen {
            return
        }

        cancelHoverTimers()
        hoverStateMachine.reset()
        viewModel.isHoveringNotch = false
        removeExpandedEventMonitors()
        viewModel.setExpanded(false)
        updateCursorTrackingState()
        ensurePanelVisible(forceTrackingUpdate: true)
    }

    // MARK: - Setup & Wiring

    private func setupHierarchy() {
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        hostingView.wantsLayer = true
        hostingView.safeAreaRegions = []
        trackingView.autoresizingMask = [.width, .height]
        trackingView.layerContentsRedrawPolicy = .onSetNeedsDisplay
        trackingView.addSubview(hostingView)

        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: trackingView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trackingView.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: trackingView.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: trackingView.bottomAnchor)
        ])

        panel.contentView = trackingView
    }

    private func bindCallbacks() {
        trackingView.onHoverChanged = { [weak self] isHovering in
            self?.handleHover(isHovering)
        }

        trackingView.onMouseMovedNormalized = { [weak self] point in
            guard let self, self.viewModel.shouldTrackLumiCursor else { return }
            self.viewModel.lumiCursorOffset = point
        }

        // Finder file drag-in immediately forces Expanded panel to File Shelf
        // (even if Shelf is hidden in dock), except when already in Apps tab.
        trackingView.onFileDragEntered = { [weak self] in
            guard let self else { return }
            let targetPage: LumiPage = self.viewModel.selectedPage == .apps ? .apps : .shelf
            self.viewModel.isFileDropOverlayVisible = true
            if !self.viewModel.isExpanded {
                self.expandNotch(toPage: targetPage)
            } else {
                self.viewModel.selectPage(targetPage, playSound: false)
            }
        }

        trackingView.onFileDragExited = { [weak self] in
            self?.viewModel.isFileDropOverlayVisible = false
        }

        trackingView.onFilesDropped = { [weak self] urls in
            guard let self else { return false }
            self.viewModel.isFileDropOverlayVisible = false
            self.viewModel.soundPlayer.play(.strongTap, settings: self.viewModel.settings)
            if self.viewModel.selectedPage == .apps {
                self.viewModel.pinnedAppsStore.add(urls: urls)
            } else {
                self.viewModel.fileShelfStore.add(urls: urls)
            }
            return true
        }

        panel.onEscapePressed = { [weak self] in
            guard let self else { return }
            if self.viewModel.isExpanded {
                self.collapseNotch(force: false)
            } else if self.viewModel.activeBriefing != nil {
                self.viewModel.dismissBriefing()
            } else if self.viewModel.activeAlert != nil {
                self.viewModel.dismissAlert()
            }
        }

        panel.onArrowKey = { [weak self] delta in
            guard let self, self.viewModel.isExpanded else { return }
            withAnimation(self.viewModel.springAnimation) {
                self.viewModel.stepVisiblePage(by: delta)
            }
        }

        // Panel origin/canvas ONLY updates on drag, reset, scale, monitor, or screen-param changes.
        viewModel.onPanelOriginChanged = { [weak self] in
            self?.updateFixedCanvasFrame(force: false)
        }

        // Capsule geometry changes (lyrics, peek, alert, expand, collapse) ONLY update hitTest rect — NEVER setFrame!
        viewModel.onCapsuleGeometryChanged = { [weak self] in
            guard let self else { return }
            if !self.viewModel.settings.hoverPeek && self.viewModel.isPeeking {
                self.cancelHoverTimers()
                self.hoverStateMachine.cancelPendingTimers()
                self.viewModel.setPeeking(false)
            }
            self.syncHitArea()
            if !self.viewModel.isExpanded && !self.panel.isVisible {
                self.panel.orderFrontRegardless()
            }
        }

        viewModel.onAlertDismissed = { [weak self] in
            self?.handleAlertDismissed()
        }

        viewModel.onRequestExpand = { [weak self] page in
            self?.expandNotch(toPage: page)
        }

        viewModel.onRequestCollapse = { [weak self] in
            self?.collapseNotch(force: true)
        }

        viewModel.onFullscreenPolicyChanged = { [weak self] hideInFullscreen in
            self?.panel.applyFullscreenBehavior(hideInFullscreen: hideInFullscreen)
        }

        viewModel.onCursorTrackingPolicyChanged = { [weak self] _ in
            self?.updateCursorTrackingState()
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: self.viewModel.settings.monitor)
                self.viewModel.hardwareMetrics = NotchHardwareMetrics.from(screen: screen)
                self.clampStoredPositionForCurrentScreen()
                self.updateFixedCanvasFrame(force: true)
                self.ensurePanelVisible(forceTrackingUpdate: true)
            }
        }

        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let action = self.hoverStateMachine.handleExternalDeactivation(context: self.currentHoverContext())
                self.applyHoverAction(action)

                let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: self.viewModel.settings.monitor)
                self.viewModel.hardwareMetrics = NotchHardwareMetrics.from(screen: screen)
                self.updateFixedCanvasFrame(force: true)
                self.ensurePanelVisible(forceTrackingUpdate: true)

                self.spaceReassertWorkItem?.cancel()
                let reassert = DispatchWorkItem { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.ensurePanelVisible(forceTrackingUpdate: true)
                    }
                }
                self.spaceReassertWorkItem = reassert
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: reassert)
            }
        }

        appActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                guard let self else { return }
                if activated == NSRunningApplication.current {
                    return
                }
                let action = self.hoverStateMachine.handleExternalDeactivation(context: self.currentHoverContext())
                self.applyHoverAction(action)
                if !self.viewModel.isExpanded {
                    self.ensurePanelVisible(forceTrackingUpdate: false)
                }
            }
        }

        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.hasTransientPanelChildOrSheet() else { return }
                let action = self.hoverStateMachine.handleExternalDeactivation(context: self.currentHoverContext())
                self.applyHoverAction(action)
            }
        }
    }

    private var currentHoverPolicy: NotchHoverPolicy {
        NotchHoverPolicy(dwellDelay: viewModel.settings.hoverDwellDelay)
    }

    private func isEditingTextInput() -> Bool {
        panel.firstResponder is NSText
    }

    private func hasTransientPanelChildOrSheet() -> Bool {
        panel.attachedSheet != nil || !(panel.childWindows ?? []).isEmpty
    }

    private func currentHoverContext() -> NotchHoverContext {
        NotchHoverContext(
            hoverPeekEnabled: viewModel.settings.hoverPeek,
            isExpanded: viewModel.isExpanded,
            isPeeking: viewModel.isPeeking,
            isPinnedOpen: viewModel.settings.keepOpen,
            isDraggingPanel: viewModel.isDraggingPanel,
            isDraggingFiles: viewModel.isFileDropOverlayVisible,
            isEditingTextInput: isEditingTextInput(),
            hasActiveAlert: viewModel.activeAlert != nil,
            hasActiveBriefing: viewModel.activeBriefing != nil
        )
    }

    private func cancelHoverTimers() {
        hoverDwellWorkItem?.cancel()
        hoverDwellWorkItem = nil
        autoCollapseWorkItem?.cancel()
        autoCollapseWorkItem = nil
    }

    private func handleHover(_ isHovering: Bool) {
        let context = currentHoverContext()
        let policy = currentHoverPolicy
        let action: NotchHoverAction = isHovering
            ? hoverStateMachine.handleMouseEntered(context: context, policy: policy)
            : hoverStateMachine.handleMouseExited(context: context, policy: policy)

        viewModel.isHoveringNotch = hoverStateMachine.isHovering
        updateCursorTrackingState()
        applyHoverAction(action)
    }

    private func applyHoverAction(_ action: NotchHoverAction) {
        switch action {
        case .none:
            return

        case .cancelPendingTimers:
            cancelHoverTimers()
            viewModel.isHoveringNotch = hoverStateMachine.isHovering
            updateCursorTrackingState()

        case .scheduleDwell(let delay, let token):
            cancelHoverTimers()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.hoverDwellWorkItem = nil
                    let stillInside = self.trackingView.isCursorInsideActiveCapsule()
                    let next = self.hoverStateMachine.handleDwellTimerFired(
                        token: token,
                        isPointerStillInsideHitbox: stillInside,
                        context: self.currentHoverContext()
                    )
                    self.viewModel.isHoveringNotch = self.hoverStateMachine.isHovering
                    self.updateCursorTrackingState()
                    self.applyHoverAction(next)
                }
            }
            hoverDwellWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)

        case .enterPeek:
            cancelHoverTimers()
            guard !viewModel.isExpanded, !viewModel.isPeeking else { return }
            viewModel.setPeeking(true)
            syncHitArea(forceTrackingUpdate: true)
            updateCursorTrackingState()

        case .scheduleAutoCollapse(let delay, let token):
            cancelHoverTimers()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.autoCollapseWorkItem = nil
                    let stillInside = self.trackingView.isCursorInsideActiveCapsule()
                    let next = self.hoverStateMachine.handleAutoCollapseTimerFired(
                        token: token,
                        isPointerStillInsideHitbox: stillInside,
                        context: self.currentHoverContext()
                    )
                    self.viewModel.isHoveringNotch = self.hoverStateMachine.isHovering
                    self.updateCursorTrackingState()
                    self.applyHoverAction(next)
                }
            }
            autoCollapseWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)

        case .collapseToIdle(let resetHover):
            cancelHoverTimers()
            if resetHover {
                viewModel.isHoveringNotch = false
                viewModel.lumiCursorOffset = .zero
            }
            if viewModel.isExpanded {
                collapseNotch(force: false)
            } else if viewModel.isPeeking {
                viewModel.setPeeking(false)
                syncHitArea(forceTrackingUpdate: true)
                updateCursorTrackingState()
            } else {
                updateCursorTrackingState()
            }
        }
    }

    private func updateCursorTrackingState() {
        let enabled = viewModel.shouldTrackLumiCursor
        trackingView.isCursorEyeTrackingEnabled = enabled
        panel.acceptsMouseMovedEvents = enabled
    }

    private func installExpandedEventMonitors() {
        removeExpandedEventMonitors()

        // Click outside panel closes expanded panel unless Pin is active.
        // Only installed while expanded — zero global monitor overhead when idle!
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.viewModel.isExpanded, !self.viewModel.settings.keepOpen, !self.viewModel.isDraggingPanel else { return }
                self.collapseNotch(force: false)
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.viewModel.isExpanded else { return event }
            if event.keyCode == 53 { // Escape
                if !self.viewModel.settings.keepOpen {
                    self.collapseNotch(force: false)
                }
                return nil
            }
            return event
        }
    }

    private func removeExpandedEventMonitors() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func clampStoredPositionForCurrentScreen() {
        guard let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: viewModel.settings.monitor) else { return }
        let s = viewModel.settings
        guard !s.posBottom && s.posSide == 0 else { return }
        let layout = viewModel.currentLayout
        let capsuleSize = CGSize(width: layout.capsuleWidth * layout.scale, height: layout.bodyHeight * layout.scale)
        let clamped = NotchGeometryEngine.clampStoredPosition(
            posX: s.posX,
            posY: s.posY,
            capsuleSize: capsuleSize,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
        if abs(clamped.posX - s.posX) > 0.5 || abs(clamped.posY - s.posY) > 0.5 {
            viewModel.settings.posX = clamped.posX
            viewModel.settings.posY = clamped.posY
        }
    }

    private func updateFixedCanvasFrame(force: Bool) {
        guard let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: viewModel.settings.monitor) else { return }
        let metrics = NotchHardwareMetrics.from(screen: screen)
        if viewModel.hardwareMetrics != metrics {
            viewModel.hardwareMetrics = metrics
        }
        viewModel.currentScreenWidth = screen.frame.width
        viewModel.currentScreenHeight = screen.frame.height

        let screenID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
        let eff = viewModel.effectiveSettingsForGeometry
        let screenChanged = (screenID != lastAppliedScreenID) || (eff.monitor != lastAppliedMonitor)
        let needsUpdate = force
            || screenChanged
            || abs(eff.scale - lastAppliedScale) > 0.001
            || abs(eff.posX - lastAppliedPosX) > 0.5
            || abs(eff.posY - lastAppliedPosY) > 0.5
            || eff.posBottom != lastAppliedPosBottom
            || eff.posSide != lastAppliedPosSide

        guard needsUpdate else {
            syncHitArea()
            return
        }

        lastAppliedScale = eff.scale
        lastAppliedMonitor = eff.monitor
        lastAppliedScreenID = screenID
        lastAppliedPosX = eff.posX
        lastAppliedPosY = eff.posY
        lastAppliedPosBottom = eff.posBottom
        lastAppliedPosSide = eff.posSide

        let frame = NotchGeometryEngine.fixedCanvasFrame(
            metrics: metrics,
            settings: eff,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame
        )
        currentCanvasSize = frame.size
        currentCanvasAnchor = NotchGeometryEngine.canvasVerticalAnchor(for: eff, screenHeight: screen.frame.height)
        viewModel.canvasVerticalAnchor = currentCanvasAnchor

        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
        syncHitArea()

        if force || screenChanged {
            warmUpBackingLayer(for: screen)
        }
    }

    /// One-shot backing-layer and cache warm-up executed at startup and when switching NSScreen.
    /// Avoids first-expand stutter without adding any idle timer or disabling App Nap.
    private func warmUpBackingLayer(for screen: NSScreen) {
        let backingScale = screen.backingScaleFactor
        trackingView.layer?.contentsScale = backingScale
        hostingView.layer?.contentsScale = backingScale
        trackingView.layoutSubtreeIfNeeded()
        hostingView.layoutSubtreeIfNeeded()
        LumiPixelRenderer.prewarm(look: viewModel.settings.lumiLook, isCalm: viewModel.settings.lumiCalm)
        viewModel.soundPlayer.prewarm(settings: viewModel.settings)
        if !viewModel.fileShelfStore.items.isEmpty {
            ShelfThumbnailCache.shared.prewarm(items: viewModel.fileShelfStore.items)
        }
    }

    private func handleAlertDismissed() {
        cancelHoverTimers()
        hoverStateMachine.reset()
        if !viewModel.isExpanded {
            viewModel.isHoveringNotch = false
            viewModel.isPeeking = false
            viewModel.lumiCursorOffset = .zero
        }
        updateCursorTrackingState()
        ensurePanelVisible(forceTrackingUpdate: true)
    }

    private func ensurePanelVisible(forceTrackingUpdate: Bool) {
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        panel.applyFullscreenBehavior(hideInFullscreen: viewModel.settings.hideInFullscreen)
        if currentCanvasSize.width <= 1 || currentCanvasSize.height <= 1 {
            updateFixedCanvasFrame(force: true)
        } else {
            syncHitArea(forceTrackingUpdate: forceTrackingUpdate)
        }
        hostingView.needsLayout = true
        panel.orderFrontRegardless()
    }

    private func syncHitArea(forceTrackingUpdate: Bool = false) {
        let canvasSize: CGSize
        if currentCanvasSize.width > 1 && currentCanvasSize.height > 1 {
            canvasSize = currentCanvasSize
        } else {
            canvasSize = trackingView.bounds.size
        }
        let rect = NotchGeometryEngine.activeCapsuleRectInCanvas(
            layout: viewModel.currentLayout,
            canvasSize: canvasSize,
            anchor: currentCanvasAnchor
        )
        trackingView.setActiveCapsuleRect(rect, forceTrackingUpdate: forceTrackingUpdate)
    }
}
