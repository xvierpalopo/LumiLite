import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import LumiLiteCore

@Suite("ShellAndGeometryAudit")
@MainActor
struct ShellAndGeometryAuditTests {
    private let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let visibleFrame = CGRect(x: 0, y: 40, width: 1512, height: 905)
    private let leftDockVisibleFrame = CGRect(x: 64, y: 0, width: 1448, height: 945)
    private let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37)

    // MARK: - A-02: 4-Corner Expanded Canvas Clamping

    @Test("A-02: fixedCanvasFrame stays fully inside visibleFrame at all 4 corners across dock edges and scales")
    func fixedCanvasFrameClampsAllFourCorners() {
        let extremeOffsets: [(NotchDockEdge, Double)] = [
            (.top, -900),     // Top-left corner
            (.top, 900),      // Top-right corner
            (.bottom, -900),  // Bottom-left corner
            (.bottom, 900),   // Bottom-right corner
            (.left, 900),     // Left-top corner
            (.left, -900),    // Left-bottom corner
            (.right, 900),    // Right-top corner
            (.right, -900)    // Right-bottom corner
        ]

        for scale in [0.8, 1.0, 1.2] {
            for (edge, offset) in extremeOffsets {
                var settings = LumiSettings()
                settings.scale = scale
                settings.applyDockPosition(edge: edge, offset: offset)

                let frame = NotchGeometryEngine.fixedCanvasFrame(
                    metrics: metrics,
                    settings: settings,
                    screenFrame: screenFrame,
                    visibleFrame: visibleFrame
                )

                #expect(frame.minX >= visibleFrame.minX - 0.5)
                #expect(frame.maxX <= visibleFrame.maxX + 0.5)
                #expect(frame.minY >= visibleFrame.minY - 0.5)
                if edge == .top {
                    // Top-docked sits flush against screenFrame.maxY (menu bar / notch).
                    #expect(abs(frame.maxY - screenFrame.maxY) <= 0.5)
                } else {
                    #expect(frame.maxY <= visibleFrame.maxY + 0.5)
                }
            }
        }
    }

    @Test("A-02: floating fixedCanvasFrame and left-dock visibleFrame never clip past edges")
    func floatingAndLeftDockVisibleFrameClamping() {
        let corners: [(Double, Double)] = [
            (-900, 10),   // Floating near top-left
            (900, 10),    // Floating near top-right
            (-900, 950),  // Floating near bottom-left
            (900, 950)    // Floating near bottom-right
        ]

        for (posX, posY) in corners {
            var settings = LumiSettings()
            settings.dockEdge = .top
            settings.dockOffset = posX
            settings.posX = posX
            settings.posY = posY

            let frame = NotchGeometryEngine.fixedCanvasFrame(
                metrics: metrics,
                settings: settings,
                screenFrame: screenFrame,
                visibleFrame: leftDockVisibleFrame
            )

            #expect(frame.minX >= leftDockVisibleFrame.minX - 0.5)
            #expect(frame.maxX <= leftDockVisibleFrame.maxX + 0.5)
            #expect(frame.minY >= leftDockVisibleFrame.minY - 0.5)
            #expect(frame.maxY <= leftDockVisibleFrame.maxY + 0.5)
        }
    }

    @Test("A-02: clampStoredEdgePosition accounts for expanded canvas width/height so corners stay unclipped")
    func clampStoredEdgePositionRespectsCanvasSize() {
        let capsuleSize = CGSize(width: 200, height: 34)
        let canvasSize = NotchGeometryEngine.fixedCanvasSize(metrics: metrics, settings: LumiSettings(), screenWidth: screenFrame.width)

        let topLeftOffset = NotchGeometryEngine.clampStoredEdgePosition(
            edge: .top,
            offset: -900,
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            canvasSize: canvasSize
        )
        #expect(screenFrame.midX + CGFloat(topLeftOffset) - canvasSize.width / 2.0 >= visibleFrame.minX - 1.0)

        let leftTopOffset = NotchGeometryEngine.clampStoredEdgePosition(
            edge: .left,
            offset: 900,
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            canvasSize: canvasSize
        )
        #expect(screenFrame.midY + CGFloat(leftTopOffset) + canvasSize.height / 2.0 <= visibleFrame.maxY + 1.0)
    }

    // MARK: - C1-01: Fullscreen Behavior

    @Test("C1-01: panelCollectionBehavior removes fullScreenAuxiliary when hideInFullscreen is enabled")
    func panelCollectionBehaviorRespectsHideInFullscreen() {
        let hidden = NotchGeometryEngine.panelCollectionBehavior(hideInFullscreen: true)
        #expect(!hidden.contains(.fullScreenAuxiliary))
        #expect(hidden.contains(.canJoinAllSpaces))
        #expect(hidden.contains(.stationary))
        #expect(hidden.contains(.ignoresCycle))

        let visible = NotchGeometryEngine.panelCollectionBehavior(hideInFullscreen: false)
        #expect(visible.contains(.fullScreenAuxiliary))
        #expect(visible.contains(.canJoinAllSpaces))
        #expect(visible.contains(.stationary))
        #expect(visible.contains(.ignoresCycle))
    }

    // MARK: - C1-03: Consistent 24pt Snap Threshold & Reachable Floating Mode

    @Test("C1-03: snap thresholds are consistently 24pt and open-screen drops resolve to floating mode")
    func consistentSnapThresholdAndFloatingMode() {
        #expect(NotchGeometryEngine.notchSnapThreshold == 24)
        #expect(NotchGeometryEngine.topEdgeMagneticPullThreshold == 24)
        #expect(NotchGeometryEngine.edgeSnapZoneThreshold == 24)

        let capsuleSize = CGSize(width: 200, height: 34)
        let canvasSize = NotchGeometryEngine.fixedCanvasSize(metrics: metrics, settings: LumiSettings(), screenWidth: screenFrame.width)

        // Drop in center of screen (> 24pt from all 4 edges) -> must resolve to .floating
        let centerDest = NotchGeometryEngine.resolveDragDestination(
            capsuleCenter: CGPoint(x: screenFrame.midX, y: screenFrame.midY),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            canvasSize: canvasSize
        )
        guard case .floating(let floatX, let floatY) = centerDest else {
            Issue.record("Expected .floating destination in screen center, got \(centerDest)")
            return
        }
        #expect(floatY > 2)

        var floatingSettings = LumiSettings()
        floatingSettings.dockEdge = .top
        floatingSettings.dockOffset = floatX
        floatingSettings.posX = floatX
        floatingSettings.posY = floatY
        floatingSettings.posBottom = false
        floatingSettings.posSide = 0
        #expect(NotchGeometryEngine.dockMode(for: floatingSettings) == .floating)

        // Drop within 24pt of top center -> snaps magnetically to physical notch
        let topNotchDest = NotchGeometryEngine.resolveDragDestination(
            capsuleCenter: CGPoint(x: screenFrame.midX + 18, y: screenFrame.maxY - 20),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            canvasSize: canvasSize
        )
        guard case .edge(let topSnap) = topNotchDest else {
            Issue.record("Expected .edge(.top) within 24pt of top edge, got \(topNotchDest)")
            return
        }
        #expect(topSnap.edge == .top)
        #expect(topSnap.offset == 0)
        #expect(topSnap.snappedToPhysicalNotch == true)

        // Drop within 24pt of left edge -> snaps to .left
        let leftEdgeDest = NotchGeometryEngine.resolveDragDestination(
            capsuleCenter: CGPoint(x: visibleFrame.minX + capsuleSize.width / 2.0 + 12, y: screenFrame.midY),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            canvasSize: canvasSize
        )
        guard case .edge(let leftSnap) = leftEdgeDest else {
            Issue.record("Expected .edge(.left) within 24pt of left edge, got \(leftEdgeDest)")
            return
        }
        #expect(leftSnap.edge == .left)
    }

    // MARK: - Structural Guards for A-01, C1-01, C1-02, C1-05, C3-01, C3-03, C3-04

    @Test("Shell structural guards verify transition, MainActor deinit, Escape gating, internal drag, and debounced notes")
    func shellStructuralGuards() throws {
        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let lumiDir = rootURL.appendingPathComponent("Sources/LumiLite")

        let notchRoot = try String(contentsOf: lumiDir.appendingPathComponent("Views/NotchRootView.swift"), encoding: .utf8)
        #expect(!notchRoot.contains("removal: .identity"))
        #expect(!notchRoot.contains("isExpandSettled"))
        #expect(notchRoot.contains("viewModel.activeBriefing == nil"))

        let notchPanel = try String(contentsOf: lumiDir.appendingPathComponent("Shell/NotchPanel.swift"), encoding: .utf8)
        #expect(notchPanel.contains("panelCollectionBehavior(hideInFullscreen: hideInFullscreen)"))

        let wheelBridge = try String(contentsOf: lumiDir.appendingPathComponent("Views/Components/HorizontalWheelBridge.swift"), encoding: .utf8)
        #expect(wheelBridge.contains("Thread.isMainThread"))
        #expect(wheelBridge.contains("DispatchQueue.main.async"))

        let trackingView = try String(contentsOf: lumiDir.appendingPathComponent("Shell/NotchTrackingView.swift"), encoding: .utf8)
        #expect(trackingView.contains("sender.draggingSource == nil"))
        #expect(trackingView.contains("shouldAcceptExternalFileDrop"))

        let windowController = try String(contentsOf: lumiDir.appendingPathComponent("Shell/NotchWindowController.swift"), encoding: .utf8)
        #expect(windowController.contains("NSApp.keyWindow === self.panel"))
        #expect(windowController.contains("FullscreenPageController.shared.presented == nil"))
        #expect(windowController.contains("self.viewModel.selectedPage != .prompter"))
        #expect(windowController.contains("self.viewModel.selectedPage == .todo"))

        let floatingNotes = try String(contentsOf: lumiDir.appendingPathComponent("Shell/FloatingNotesController.swift"), encoding: .utf8)
        #expect(floatingNotes.contains("panel.contentView = nil"))
        #expect(floatingNotes.contains("window.contentView = nil"))
        #expect(floatingNotes.contains("scheduleDebouncedFrameSave"))
    }
}
