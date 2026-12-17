import AppKit
import LumiLiteCore
import SwiftUI

@MainActor
public final class NotchWindowController {
    private let viewModel: NotchViewModel
    private let panel: NotchPanel
    private let trackingView: NotchTrackingView
    private let hostingView: NotchHostingView<NotchRootView>
    private var snapIndicatorWindow: EdgeSnapIndicatorWindow?

    private var currentCanvasSize: CGSize = .zero
    private var currentCanvasAnchor: NotchCanvasVerticalAnchor = .top
    private var lastAppliedScale: Double = 1.0
    private var lastAppliedMonitor: Int = 0
    private var lastAppliedScreenID: CGDirectDisplayID? = nil
    private var lastAppliedPosX: Double = 0
    private var lastAppliedPosY: Double = 0
    private var lastAppliedPosBottom: Bool = false
    private var lastAppliedPosSide: Int = 0
    private var lastAppliedDockEdge: NotchDockEdge = .top
    private var lastAppliedDockOffset: Double = 0
    private var isAnimatingEdgeSnap: Bool = false
    private var dragStartScreenPoint: CGPoint? = nil
    private var dragStartPanelOrigin: CGPoint? = nil
    private var lastDragDestination: NotchDragDestination? = nil

    private var hoverStateMachine = NotchHoverStateMachine()
    private var hoverDwellWorkItem: DispatchWorkItem?
    private var autoCollapseWorkItem: DispatchWorkItem?
    private var spaceReassertWorkItem: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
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
        self.hostingView = NotchHostingView(
            rootView: NotchRootView(
                viewModel: viewModel,
                onDragBegan: nil,
                onDragChanged: nil,
                onDragEnded: nil
            )
        )

        setupHierarchy()
        bindCallbacks()
        self.hostingView.rootView = NotchRootView(
            viewModel: viewModel,
            onDragBegan: { [weak self] pt in self?.beginEdgeDrag(at: pt) },
            onDragChanged: { [weak self] pt in self?.updateEdgeDrag(at: pt) },
            onDragEnded: { [weak self] pt in self?.endEdgeDrag(at: pt) }
        )
        panel.applyFullscreenBehavior(hideInFullscreen: viewModel.settings.hideInFullscreen)
        updateCursorTrackingState()
        syncHitArea()
    }

    public func show() {
        viewModel.isPanelVisible = true
        clampStoredPositionForCurrentScreen()
        updateFixedCanvasFrame(force: true)
        panel.orderFrontRegardless()
    }

    public func close() {
        viewModel.isPanelVisible = false
        cancelHoverTimers()
        hoverStateMachine.reset()
        spaceReassertWorkItem?.cancel()
        spaceReassertWorkItem = nil
        snapIndicatorWindow?.hide()
        removeExpandedEventMonitors()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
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
        withAnimation(viewModel.springAnimation) {
            viewModel.setExpanded(true)
        }
        syncHitArea(forceTrackingUpdate: false)

        DispatchQueue.main.async { [weak self] in
            guard let self, self.viewModel.isExpanded else { return }
            self.panel.makeKey()
        }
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
        withAnimation(viewModel.springAnimation) {
            viewModel.setExpanded(false)
        }
        updateCursorTrackingState()
        ensurePanelVisible(forceTrackingUpdate: false)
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

        trackingView.onMouseMovedInside = { [weak self] in
            self?.handleSelfHealingMouseMoved()
        }

        trackingView.onMouseMovedNormalized = { [weak self] point in
            guard let self, self.viewModel.settings.lumi, self.viewModel.settings.lumiLook.follow != .off else { return }
            if self.viewModel.isExpanded {
                self.viewModel.lumiCursorOffset = point
            } else {
                let bias = LumiCursorDirectionBias.from(normalizedX: point.x).idleGazeOffset
                self.viewModel.lumiCursorOffset = CGPoint(x: bias.x, y: point.y * 0.35)
            }
        }

        trackingView.onDirectClick = { [weak self] in
            self?.handleDirectCapsuleClick()
        }

        trackingView.onDragBegan = { [weak self] pt in
            self?.beginEdgeDrag(at: pt)
        }

        trackingView.onDragChanged = { [weak self] pt in
            self?.updateEdgeDrag(at: pt)
        }

        trackingView.onDragEnded = { [weak self] pt in
            self?.endEdgeDrag(at: pt)
        }

        trackingView.onResetPositionRequested = { [weak self] in
            self?.viewModel.resetPositionToNotch()
        }

        // Finder file drag-in immediately forces Expanded panel to File Shelf
        // (even if Shelf is hidden in dock), except when already in Apps or To-do tab.
        trackingView.shouldAcceptExternalFileDrop = { [weak self] in
            guard let self else { return true }
            return !(self.viewModel.isExpanded && self.viewModel.selectedPage == .todo)
        }

        trackingView.onFileDragEntered = { [weak self] in
            guard let self else { return }
            if self.viewModel.isExpanded && self.viewModel.selectedPage == .todo {
                return
            }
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
                withAnimation(self.viewModel.springAnimation) {
                    self.viewModel.setPeeking(false)
                }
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

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: self.viewModel.settings.monitor) else { return }
                self.warmUpBackingLayer(for: screen)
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
        panel.firstResponder is NSText || panel.firstResponder is NSTextField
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
        if !hoverStateMachine.isHovering && !viewModel.isExpanded {
            viewModel.lumiCursorOffset = .zero
        }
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
            withAnimation(viewModel.springAnimation) {
                viewModel.setPeeking(true)
            }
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
                withAnimation(viewModel.springAnimation) {
                    viewModel.setPeeking(false)
                }
                syncHitArea(forceTrackingUpdate: true)
                updateCursorTrackingState()
            } else {
                updateCursorTrackingState()
            }
        }
    }

    private func handleSelfHealingMouseMoved() {
        let action = hoverStateMachine.handleMouseMovedInside(
            context: currentHoverContext(),
            policy: currentHoverPolicy
        )
        viewModel.isHoveringNotch = hoverStateMachine.isHovering
        if !hoverStateMachine.isHovering && !viewModel.isExpanded {
            viewModel.lumiCursorOffset = .zero
        }
        updateCursorTrackingState()
        applyHoverAction(action)
    }

    private func handleDirectCapsuleClick() {
        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
        if case .nowPlaying = viewModel.activeAlert {
            expandNotch(toPage: .media)
        } else if case .pomodoroDone = viewModel.activeAlert {
            expandNotch(toPage: .timer)
        } else if case .lumiDeadline = viewModel.activeAlert {
            expandNotch(toPage: .deadlines)
        } else if case .weatherProactive = viewModel.activeAlert {
            expandNotch(toPage: .weather)
        } else {
            expandNotch(toPage: nil)
        }
    }

    private func beginEdgeDrag(at screenPoint: CGPoint) {
        cancelHoverTimers()
        hoverStateMachine.cancelPendingTimers()
        viewModel.isHoveringNotch = false
        viewModel.isPeeking = false
        viewModel.isDraggingPanel = true
        dragStartScreenPoint = screenPoint
        dragStartPanelOrigin = panel.frame.origin
        lastDragDestination = nil
    }

    private func updateEdgeDrag(at screenPoint: CGPoint) {
        guard let startPt = dragStartScreenPoint,
              let startOrigin = dragStartPanelOrigin,
              let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: viewModel.settings.monitor) else {
            return
        }

        let dx = screenPoint.x - startPt.x
        let dy = screenPoint.y - startPt.y
        panel.setFrameOrigin(NSPoint(x: (startOrigin.x + dx).rounded(), y: (startOrigin.y + dy).rounded()))

        let layout = viewModel.currentLayout
        let capsuleSize = CGSize(width: layout.capsuleWidth * layout.scale, height: layout.bodyHeight * layout.scale)
        let localCapsule = NotchGeometryEngine.activeCapsuleRectInCanvas(
            layout: layout,
            canvasSize: currentCanvasSize,
            anchor: currentCanvasAnchor
        )
        let screenCapsuleCenter = CGPoint(
            x: panel.frame.origin.x + localCapsule.midX,
            y: panel.frame.origin.y + localCapsule.midY
        )

        let destination = NotchGeometryEngine.resolveDragDestination(
            capsuleCenter: screenCapsuleCenter,
            capsuleSize: capsuleSize,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            canvasSize: currentCanvasSize
        )
        lastDragDestination = destination

        switch destination {
        case .edge(let snap):
            if snapIndicatorWindow == nil {
                snapIndicatorWindow = EdgeSnapIndicatorWindow()
            }
            snapIndicatorWindow?.show(snapResult: snap, accentColor: NSColor(viewModel.effectiveAccentColor))
        case .floating:
            snapIndicatorWindow?.hide()
        }
    }

    private func endEdgeDrag(at screenPoint: CGPoint) {
        updateEdgeDrag(at: screenPoint)
        snapIndicatorWindow?.hide()

        let screen = NotchHardwareMetrics.preferredScreen(monitorIndex: viewModel.settings.monitor)
        let oldLayout = viewModel.currentLayout
        let oldLocalCapsule = NotchGeometryEngine.activeCapsuleRectInCanvas(
            layout: oldLayout,
            canvasSize: currentCanvasSize,
            anchor: currentCanvasAnchor
        )
        let oldScreenCapsuleCenter = CGPoint(
            x: panel.frame.origin.x + oldLocalCapsule.midX,
            y: panel.frame.origin.y + oldLocalCapsule.midY
        )

        let destination = lastDragDestination ?? .edge(
            NotchEdgeSnapResult(
                edge: viewModel.settings.resolvedDockEdge,
                offset: viewModel.settings.resolvedDockOffset,
                snappedToPhysicalNotch: false,
                indicatorFrame: .zero
            )
        )

        dragStartScreenPoint = nil
        dragStartPanelOrigin = nil
        lastDragDestination = nil
        viewModel.isDraggingPanel = false
        isAnimatingEdgeSnap = true

        var updated = viewModel.settings
        var snappedToPhysicalNotch = false
        switch destination {
        case .edge(let snap):
            updated.applyDockPosition(edge: snap.edge, offset: snap.offset)
            snappedToPhysicalNotch = snap.snappedToPhysicalNotch
        case .floating(let posX, let posY):
            updated.dockEdge = .top
            updated.dockOffset = posX
            updated.posX = posX
            updated.posY = max(3, posY)
            updated.posBottom = false
            updated.posSide = 0
        }
        viewModel.settings = updated

        if let screen {
            let metrics = NotchHardwareMetrics.from(screen: screen)
            let eff = viewModel.effectiveSettingsForGeometry
            let targetFrame = NotchGeometryEngine.fixedCanvasFrame(
                metrics: metrics,
                settings: eff,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
            let newAnchor = NotchGeometryEngine.canvasVerticalAnchor(for: eff, screenHeight: screen.frame.height)
            currentCanvasSize = targetFrame.size
            currentCanvasAnchor = newAnchor
            viewModel.canvasVerticalAnchor = newAnchor

            lastAppliedScale = eff.scale
            lastAppliedMonitor = eff.monitor
            lastAppliedPosX = eff.posX
            lastAppliedPosY = eff.posY
            lastAppliedPosBottom = eff.posBottom
            lastAppliedPosSide = eff.posSide
            lastAppliedDockEdge = eff.resolvedDockEdge
            lastAppliedDockOffset = eff.resolvedDockOffset

            // Compensate for anchor change so the capsule stays at the exact release pixel before the 0.28s glide.
            let newLocalCapsule = NotchGeometryEngine.activeCapsuleRectInCanvas(
                layout: viewModel.currentLayout,
                canvasSize: targetFrame.size,
                anchor: newAnchor
            )
            let preAnimationFrame = NSRect(
                x: (oldScreenCapsuleCenter.x - newLocalCapsule.midX).rounded(),
                y: (oldScreenCapsuleCenter.y - newLocalCapsule.midY).rounded(),
                width: targetFrame.size.width,
                height: targetFrame.size.height
            )
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.setFrame(preAnimationFrame, display: true)
            CATransaction.commit()

            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(targetFrame, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isAnimatingEdgeSnap = false
                    self.syncHitArea(forceTrackingUpdate: true)
                    if snappedToPhysicalNotch {
                        self.viewModel.soundPlayer.play(.tap, settings: self.viewModel.settings)
                    }
                }
            })
        } else {
            isAnimatingEdgeSnap = false
            updateFixedCanvasFrame(force: true)
        }
    }

    private func updateCursorTrackingState() {
        let eyeEnabled = viewModel.settings.lumi && viewModel.settings.lumiLook.follow != .off
        trackingView.isCursorEyeTrackingEnabled = eyeEnabled
        panel.acceptsMouseMovedEvents = viewModel.shouldTrackLumiCursor && viewModel.isExpanded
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
            guard let self,
                  event.keyCode == 53,
                  self.viewModel.isExpanded,
                  NSApp.keyWindow === self.panel,
                  (event.window == nil || event.window === self.panel),
                  !self.hasTransientPanelChildOrSheet(),
                  FullscreenPageController.shared.presented == nil,
                  !self.isEditingTextInput(),
                  self.viewModel.selectedPage != .prompter else {
                return event
            }
            if !self.viewModel.settings.keepOpen {
                self.collapseNotch(force: false)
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
        let layout = viewModel.currentLayout
        let capsuleSize = CGSize(width: layout.capsuleWidth * layout.scale, height: layout.bodyHeight * layout.scale)

        let canvasSize = NotchGeometryEngine.fixedCanvasSize(
            metrics: viewModel.hardwareMetrics,
            settings: s,
            screenWidth: screen.frame.width
        )

        // Preserve floating mode and clamp inside visibleFrame instead of forcing onto an edge.
        if NotchGeometryEngine.dockMode(for: s) == .floating {
            let effectiveSize = CGSize(
                width: max(capsuleSize.width, canvasSize.width),
                height: max(capsuleSize.height, canvasSize.height)
            )
            let clamped = NotchGeometryEngine.clampStoredPosition(
                posX: s.posX,
                posY: s.posY,
                capsuleSize: effectiveSize,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
            let clampedY = max(3, clamped.posY)
            if abs(clamped.posX - s.posX) > 0.5 || abs(clampedY - s.posY) > 0.5 || abs(s.dockOffset - clamped.posX) > 0.5 {
                var updated = s
                updated.dockEdge = .top
                updated.dockOffset = clamped.posX
                updated.posX = clamped.posX
                updated.posY = clampedY
                updated.posBottom = false
                updated.posSide = 0
                viewModel.settings = updated
            }
            return
        }

        let edge = s.resolvedDockEdge
        let offset = s.resolvedDockOffset
        let clampedOffset = NotchGeometryEngine.clampStoredEdgePosition(
            edge: edge,
            offset: offset,
            capsuleSize: capsuleSize,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            canvasSize: canvasSize
        )
        if abs(clampedOffset - offset) > 0.5 || s.dockEdge != edge || abs(s.dockOffset - clampedOffset) > 0.5 {
            var updated = s
            updated.applyDockPosition(edge: edge, offset: clampedOffset)
            viewModel.settings = updated
        }
    }

    private func updateFixedCanvasFrame(force: Bool) {
        guard !viewModel.isDraggingPanel, !isAnimatingEdgeSnap else { return }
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
        let effEdge = eff.resolvedDockEdge
        let effOffset = eff.resolvedDockOffset
        let screenChanged = (screenID != lastAppliedScreenID) || (eff.monitor != lastAppliedMonitor)
        let needsUpdate = force
            || screenChanged
            || abs(eff.scale - lastAppliedScale) > 0.001
            || abs(eff.posX - lastAppliedPosX) > 0.5
            || abs(eff.posY - lastAppliedPosY) > 0.5
            || eff.posBottom != lastAppliedPosBottom
            || eff.posSide != lastAppliedPosSide
            || effEdge != lastAppliedDockEdge
            || abs(effOffset - lastAppliedDockOffset) > 0.5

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
        lastAppliedDockEdge = effEdge
        lastAppliedDockOffset = effOffset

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
        let targetLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        if panel.level != targetLevel {
            panel.level = targetLevel
        }
        panel.applyFullscreenBehavior(hideInFullscreen: viewModel.settings.hideInFullscreen)
        if currentCanvasSize.width <= 1 || currentCanvasSize.height <= 1 {
            updateFixedCanvasFrame(force: true)
        } else {
            syncHitArea(forceTrackingUpdate: forceTrackingUpdate)
        }
        if !panel.isVisible {
            hostingView.needsLayout = true
            panel.orderFrontRegardless()
        }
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
        let hasInteractiveAlert: Bool = {
            if case .weatherProactive = viewModel.activeAlert { return true }
            return false
        }()
        trackingView.dockEdge = viewModel.effectiveSettingsForGeometry.resolvedDockEdge
        trackingView.handlesDirectClickAndDrag = (!viewModel.isExpanded && viewModel.activeBriefing == nil && !hasInteractiveAlert)
        trackingView.resetPositionMenuTitle = viewModel.settings.language == .id
            ? "Reset posisi ke Notch"
            : "Reset position to Notch"
        trackingView.setActiveCapsuleRect(rect, forceTrackingUpdate: forceTrackingUpdate)
    }
}
