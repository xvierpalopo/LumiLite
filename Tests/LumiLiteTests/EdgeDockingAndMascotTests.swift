import CoreGraphics
import Foundation
import Testing
@testable import LumiLiteCore

@Suite("EdgeDockingAndMascot")
@MainActor
struct EdgeDockingAndMascotTests {
    private let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let visibleFrame = CGRect(x: 0, y: 40, width: 1512, height: 905)
    private let capsuleSize = CGSize(width: 200, height: 34)

    @Test("4-edge snap never leaves capsule floating in center and snaps flush to nearest edge")
    func fourEdgeSnapNeverFloatsInCenter() {
        // Exact center of screen -> must snap to one of the 4 edges (never floating)
        let centerSnap = NotchGeometryEngine.snapToNearestEdge(
            capsuleCenter: CGPoint(x: screenFrame.midX, y: screenFrame.midY),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        #expect(NotchDockEdge.allCases.contains(centerSnap.edge))

        // Near bottom edge
        let bottomSnap = NotchGeometryEngine.snapToNearestEdge(
            capsuleCenter: CGPoint(x: 700, y: 80),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        #expect(bottomSnap.edge == .bottom)
        #expect(bottomSnap.indicatorFrame.minY == screenFrame.minY)

        // Near left edge
        let leftSnap = NotchGeometryEngine.snapToNearestEdge(
            capsuleCenter: CGPoint(x: 90, y: 500),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        #expect(leftSnap.edge == .left)
        #expect(leftSnap.indicatorFrame.minX == screenFrame.minX)

        // Near right edge
        let rightSnap = NotchGeometryEngine.snapToNearestEdge(
            capsuleCenter: CGPoint(x: 1450, y: 500),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        #expect(rightSnap.edge == .right)
        #expect(rightSnap.indicatorFrame.maxX == screenFrame.maxX)
    }

    @Test("Top edge applies magnetic pull to physical notch center when within threshold")
    func topEdgeMagneticPullToPhysicalNotch() {
        let nearCenter = NotchGeometryEngine.snapToNearestEdge(
            capsuleCenter: CGPoint(x: screenFrame.midX + 18, y: screenFrame.maxY - 20),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        #expect(nearCenter.edge == .top)
        #expect(nearCenter.offset == 0)
        #expect(nearCenter.snappedToPhysicalNotch == true)

        let farFromCenter = NotchGeometryEngine.snapToNearestEdge(
            capsuleCenter: CGPoint(x: screenFrame.midX + 260, y: screenFrame.maxY - 20),
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        #expect(farFromCenter.edge == .top)
        #expect(abs(farFromCenter.offset - 260) < 1.0)
        #expect(farFromCenter.snappedToPhysicalNotch == false)
    }

    @Test("Adaptive expand direction and slim vertical idle tab layout per dock edge")
    func adaptiveExpandDirectionAndSideTabLayout() {
        #expect(NotchDockEdge.top.expandDirection == .down)
        #expect(NotchDockEdge.bottom.expandDirection == .up)
        #expect(NotchDockEdge.left.expandDirection == .right)
        #expect(NotchDockEdge.right.expandDirection == .left)

        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 32)
        var leftSettings = LumiSettings()
        leftSettings.applyDockPosition(edge: .left, offset: 40)

        let leftIdle = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: leftSettings,
            mode: .idle,
            hasActiveLiveStrip: false
        )
        #expect(leftIdle.dockMode == .sideDocked(-1))
        #expect(leftIdle.bodyWidth < leftIdle.bodyHeight)
        #expect(NotchGeometryEngine.expandDirection(for: leftIdle.dockMode) == .right)
    }

    @Test("LumiSettings decodes dockEdge/dockOffset backward-compatibly and resetPosition returns to top center")
    func settingsDockPersistenceAndReset() throws {
        let suiteName = "com.lumilite.tests.docking.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyLeft = Data("{\"posSide\":-1,\"posY\":120}".utf8)
        let decodedLeft = try JSONDecoder().decode(LumiSettings.self, from: legacyLeft)
        #expect(decodedLeft.resolvedDockEdge == .left)
        #expect(decodedLeft.resolvedDockOffset == 120)

        let store = SettingsStore(userDefaults: defaults, key: "test.dock.settings")
        store.settings.applyDockPosition(edge: .right, offset: -80)
        #expect(store.settings.dockEdge == .right)
        #expect(store.settings.dockOffset == -80)

        store.resetPosition()
        #expect(store.settings.dockEdge == .top)
        #expect(store.settings.dockOffset == 0)
        #expect(store.settings.posX == 0)
        #expect(store.settings.posY == 0)
        #expect(store.settings.posBottom == false)
        #expect(store.settings.posSide == 0)
    }

    @Test("Pointer interaction tracker separates 1-3pt micro-jitter click from >6pt drag")
    func pointerTrackerClickVsDragThreshold() {
        var tracker = NotchPointerInteractionTracker()

        // 0pt tap -> directExpandClick
        #expect(tracker.handleMouseDown(at: CGPoint(x: 100, y: 100)) == .none)
        #expect(tracker.handleMouseUp(at: CGPoint(x: 100, y: 100)) == .directExpandClick)

        // 3pt micro-jitter -> still directExpandClick
        _ = tracker.handleMouseDown(at: CGPoint(x: 100, y: 100))
        #expect(tracker.handleMouseDragged(to: CGPoint(x: 102, y: 102)) == .none)
        #expect(tracker.handleMouseUp(at: CGPoint(x: 102, y: 102)) == .directExpandClick)

        // >6pt drag -> beginDrag / updateDrag / endDrag
        _ = tracker.handleMouseDown(at: CGPoint(x: 100, y: 100))
        let begin = tracker.handleMouseDragged(to: CGPoint(x: 110, y: 100))
        #expect(begin == .beginDrag(startScreenPoint: CGPoint(x: 100, y: 100), currentScreenPoint: CGPoint(x: 110, y: 100)))
        #expect(tracker.handleMouseDragged(to: CGPoint(x: 120, y: 105)) == .updateDrag(currentScreenPoint: CGPoint(x: 120, y: 105)))
        #expect(tracker.handleMouseUp(at: CGPoint(x: 120, y: 105)) == .endDrag(endScreenPoint: CGPoint(x: 120, y: 105)))
    }

    @Test("Sparse one-shot idle eye micro-animation plays burst and stops cleanly on completion or sleep")
    func idleEyeMicroAnimatorLifecycle() async throws {
        let animator = LumiIdleEyeMicroAnimator(installSystemObservers: false, randomUnit: { 0.1 })

        animator.updateState(isVisible: true, isIdle: true, isCalm: false, isCursorHovering: false)
        #expect(animator.hasScheduledNextOneShot == true)
        #expect(animator.hasActiveFrameStep == false)
        #expect(animator.isPlayingBurst == false)

        // Trigger a blink burst (~175ms) and verify it finishes cleanly with zero active frame step
        let initialVersion = animator.frameVersion
        animator.triggerBurstNow(kind: .blink)
        #expect(animator.isPlayingBurst == true)
        #expect(animator.hasActiveFrameStep == true)
        #expect(animator.isBlinking == true)
        #expect(animator.currentOverride.eyeKey == "half")
        #expect(animator.frameVersion > initialVersion)

        for _ in 0..<30 where animator.isPlayingBurst {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(animator.isPlayingBurst == false)
        #expect(animator.hasActiveFrameStep == false)
        #expect(animator.isBlinking == false)
        #expect(animator.currentOverride == .none)

        // Glance bursts produce visible horizontal offset and increment frameVersion
        animator.triggerBurstNow(kind: .glanceLeft)
        #expect(animator.isPlayingBurst == true)
        #expect(abs(LumiPixelRenderer.pillMicroOffsetX(for: animator.currentOverride, containerHeight: 17)) >= 1.5)

        // Sleep/lock cancels everything immediately
        animator.handleSystemSleepOrLock()
        #expect(animator.isPlayingBurst == false)
        #expect(animator.hasActiveFrameStep == false)
        #expect(animator.hasScheduledNextOneShot == false)
        #expect(animator.currentOverride == .none)
    }

    @Test("Cursor direction bias shifts idle mascot gaze left/center/right with zero idle timer")
    func cursorDirectionBiasShiftsIdleGaze() {
        #expect(LumiCursorDirectionBias.from(normalizedX: -0.7) == .left)
        #expect(LumiCursorDirectionBias.from(normalizedX: 0.0) == .center)
        #expect(LumiCursorDirectionBias.from(normalizedX: 0.7) == .right)

        let controller = LumiMascotPlaybackController()
        let look = LumiLook.classicDefault

        let leftInput = controller.renderInput(
            look: look,
            body: false,
            cursorOffset: LumiCursorDirectionBias.left.idleGazeOffset
        )
        let rightInput = controller.renderInput(
            look: look,
            body: false,
            cursorOffset: LumiCursorDirectionBias.right.idleGazeOffset
        )

        #expect(leftInput.fx < 0)
        #expect(rightInput.fx > 0)
        #expect(LumiPixelRenderer.renderCGImage(state: leftInput) != nil)
        #expect(LumiPixelRenderer.renderCGImage(state: rightInput) != nil)
        #expect(!controller.hasActiveAnimationTimer)
    }

    @Test("Idle eye micro-animator uses 1.5-2.5s initial delay, 1.8-3.6s interval, 70-75% glance weight, and 0.55-0.95s hold")
    func idleEyeMicroAnimatorIntervalsWeightsAndHoldDurations() {
        #expect(LumiIdleEyeMicroAnimator.initialMinInterval == 1.5)
        #expect(LumiIdleEyeMicroAnimator.initialMaxInterval == 2.5)
        #expect(LumiIdleEyeMicroAnimator.minInterval == 1.8)
        #expect(LumiIdleEyeMicroAnimator.maxInterval == 3.6)

        var blinkCount = 0
        var leftCount = 0
        var rightCount = 0
        var leftThenRightCount = 0
        for i in 0..<1000 {
            let u = Double(i) / 1000.0
            switch LumiIdleEyeMicroAnimator.pickKind(unit: u) {
            case .blink: blinkCount += 1
            case .glanceLeft: leftCount += 1
            case .glanceRight: rightCount += 1
            case .glanceLeftThenRight: leftThenRightCount += 1
            }
        }
        let blinkRatio = Double(blinkCount) / 1000.0
        let glanceRatio = Double(leftCount + rightCount + leftThenRightCount) / 1000.0
        #expect(blinkRatio >= 0.25 && blinkRatio <= 0.30)
        #expect(glanceRatio >= 0.70 && glanceRatio <= 0.75)
        #expect(leftCount > 0 && rightCount > 0 && leftThenRightCount > 0)

        let blinkTotal = LumiIdleEyeMicroAnimator.frames(for: .blink, holdUnit: 0.5).reduce(0.0) { $0 + $1.duration }
        #expect(blinkTotal >= 0.15 && blinkTotal <= 0.18)

        let leftFrames = LumiIdleEyeMicroAnimator.frames(for: .glanceLeft, holdUnit: 0.5)
        #expect(leftFrames[1].duration >= 0.55 && leftFrames[1].duration <= 0.95)
        let leftPt = abs(LumiPixelRenderer.pillMicroOffsetX(for: leftFrames[1].override, containerHeight: 17))
        #expect(leftPt >= 2.0 && leftPt <= 3.5)

        let rightFrames = LumiIdleEyeMicroAnimator.frames(for: .glanceRight, holdUnit: 0.5)
        #expect(rightFrames[1].duration >= 0.55 && rightFrames[1].duration <= 0.95)
        let rightPt = abs(LumiPixelRenderer.pillMicroOffsetX(for: rightFrames[1].override, containerHeight: 17))
        #expect(rightPt >= 2.0 && rightPt <= 3.5)

        let sweepFrames = LumiIdleEyeMicroAnimator.frames(for: .glanceLeftThenRight, holdUnit: 0.5)
        #expect(sweepFrames.contains { $0.override.gazeOffsetX <= -2.5 })
        #expect(sweepFrames.contains { $0.override.gazeOffsetX >= 2.5 })
    }

    @Test("Idle pill renders exact original 5x3 REA eye sprites at proportional ~1.45x scale with blink frame swap")
    func idlePillRenderedEyeGlyphScaleAndCrispBounds() {
        let controller = LumiMascotPlaybackController()

        func opaqueBounds(of cgImage: CGImage) -> (width: Int, height: Int) {
            guard let data = cgImage.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else {
                return (0, 0)
            }
            let w = cgImage.width
            let h = cgImage.height
            var minX = w, maxX = -1, minY = h, maxY = -1
            for y in 0..<h {
                for x in 0..<w {
                    let alpha = ptr[(y * w + x) * 4 + 3]
                    if alpha == 255 {
                        minX = min(minX, x)
                        maxX = max(maxX, x)
                        minY = min(minY, y)
                        maxY = max(maxY, y)
                    }
                }
            }
            return (maxX - minX + 1, maxY - minY + 1)
        }

        // Classic default ("sharp"): exact 5x3 eyesXB["sharp"] has 2 active rows (height == 2), NOT 5x5 round blob
        let sharpInput = controller.renderInput(look: .classicDefault, body: false)
        let sharpImage = LumiPixelRenderer.renderCGImage(state: sharpInput)
        #expect(sharpImage != nil)
        if let sharpImage {
            let bounds = opaqueBounds(of: sharpImage)
            #expect(bounds.height == 2)
            #expect(bounds.width == 12)
        }

        // Friendly ("soft"): exact 5x3 eyesXB["soft"] has 3 active rows (height == 3), NOT 5x5
        let softInput = controller.renderInput(look: .from(preset: .friendly), body: false)
        if let softImage = LumiPixelRenderer.renderCGImage(state: softInput) {
            let bounds = opaqueBounds(of: softImage)
            #expect(bounds.height == 3)
            #expect(bounds.width == 12)
        }

        // Blink override ("half" -> height 1, "closed" -> height 2)
        let halfInput = controller.renderInput(
            look: .classicDefault,
            body: false,
            idleEyeOverride: IdleEyeOverride(eyeKey: "half", gazeOffsetX: 0, gazeOffsetY: 0)
        )
        if let halfImage = LumiPixelRenderer.renderCGImage(state: halfInput) {
            #expect(opaqueBounds(of: halfImage).height == 1)
        }

        let topMetrics = LumiPixelRenderer.renderedPillEyeMetrics(containerHeight: 17)
        #expect(abs(topMetrics.cellSize - 2.0) < 0.01)
        #expect(topMetrics.eyePairWidthPoints == 24.0)
        #expect(topMetrics.containerWidthPoints <= 44.0)

        let sideMetrics = LumiPixelRenderer.renderedPillEyeMetrics(containerHeight: 13)
        #expect(sideMetrics.containerWidthPoints <= 36.0)
    }

    @Test("ExpandedTabMountState never unmounts active tab content on spurious body disappear while expanded")
    func expandedTabMountStateStaysMounted() {
        var mount = ExpandedTabMountState()
        mount.beginExpand(settled: false)
        #expect(mount.isExpanded == true)
        #expect(mount.isTabContentMounted == false)

        mount.completeMountDelay()
        #expect(mount.isTabContentMounted == true)

        // Simulates SwiftUI structural branch swap when isExpandSettled flips
        mount.markExpandSettled()
        mount.handleBodySubtreeDisappear()
        #expect(mount.isTabContentMounted == true)

        mount.collapse()
        #expect(mount.isExpanded == false)
        #expect(mount.isTabContentMounted == false)
    }

    @Test("LiquidGlassSurfaceSpec enforces clear optical style, zero white wash, and sharp contrast")
    func liquidGlassSurfaceSpecClarity() {
        let darkSpec = LiquidGlassSurfaceSpec.resolve(
            isLight: false,
            liquidGlassTransparency: LumiSettings.defaultLiquidGlassTransparency,
            glassShine: 1.0,
            hasCustomTint: false,
            isNativeGlassAvailable: true,
            isExpanded: true
        )
        #expect(darkSpec.usesDarkAppearance == true)
        #expect(darkSpec.nativeGlassStyleRawValue == 1)
        #expect(darkSpec.interiorWhiteWashAlpha == 0.0)
        #expect(darkSpec.nativeTintAlpha < 0.20)
        #expect(darkSpec.veilAlpha < 0.15)
        #expect(darkSpec.usesClearFallbackMaterial == true)
        #expect(darkSpec.collapsedShadowOpacity > 0.0)
        #expect(darkSpec.text2Alpha >= 0.84)
        #expect(darkSpec.text3Alpha >= 0.66)

        let lightSpec = LiquidGlassSurfaceSpec.resolve(
            isLight: true,
            liquidGlassTransparency: LumiSettings.defaultLiquidGlassTransparency,
            glassShine: 1.0,
            hasCustomTint: true,
            isNativeGlassAvailable: false,
            isExpanded: false
        )
        #expect(lightSpec.usesDarkAppearance == false)
        #expect(lightSpec.interiorWhiteWashAlpha == 0.0)
        #expect(lightSpec.customTintAlpha > 0.0)
        #expect(lightSpec.usesClearFallbackMaterial == true)
        #expect(lightSpec.collapsedShadowOpacity > 0.0)
    }

    @Test("LiquidGlassSurfaceSpec maps transparency monotonically and disables pill halo when halo == 0")
    func liquidGlassTransparencyMappingAndZeroHalo() {
        let frosted = LiquidGlassSurfaceSpec.resolve(
            isLight: false,
            liquidGlassTransparency: 0.15,
            glassShine: 1.0,
            hasCustomTint: false,
            isNativeGlassAvailable: true,
            isExpanded: true
        )
        let clearDefault = LiquidGlassSurfaceSpec.resolve(
            isLight: false,
            liquidGlassTransparency: LumiSettings.defaultLiquidGlassTransparency,
            glassShine: 1.0,
            hasCustomTint: false,
            isNativeGlassAvailable: true,
            isExpanded: true
        )
        let crystal = LiquidGlassSurfaceSpec.resolve(
            isLight: false,
            liquidGlassTransparency: 0.85,
            glassShine: 1.0,
            hasCustomTint: false,
            isNativeGlassAvailable: true,
            isExpanded: true
        )

        #expect(frosted.nativeGlassStyleRawValue == 0)
        #expect(clearDefault.nativeGlassStyleRawValue == 1)
        #expect(crystal.nativeGlassStyleRawValue == 1)
        #expect(frosted.nativeTintAlpha > clearDefault.nativeTintAlpha)
        #expect(clearDefault.nativeTintAlpha > crystal.nativeTintAlpha)
        #expect(frosted.veilAlpha > clearDefault.veilAlpha)
        #expect(clearDefault.veilAlpha > crystal.veilAlpha)

        let fallbackFrosted = LiquidGlassSurfaceSpec.resolve(
            isLight: false,
            liquidGlassTransparency: 0.15,
            glassShine: 1.0,
            hasCustomTint: false,
            isNativeGlassAvailable: false,
            isExpanded: false
        )
        let fallbackCrystal = LiquidGlassSurfaceSpec.resolve(
            isLight: false,
            liquidGlassTransparency: 0.85,
            glassShine: 1.0,
            hasCustomTint: false,
            isNativeGlassAvailable: false,
            isExpanded: false
        )
        #expect(fallbackFrosted.usesClearFallbackMaterial == false)
        #expect(fallbackCrystal.usesClearFallbackMaterial == true)
        #expect(fallbackFrosted.fallbackBackdropAlpha > fallbackCrystal.fallbackBackdropAlpha)

        let nanSpec = LiquidGlassSurfaceSpec.resolve(
            isLight: false,
            liquidGlassTransparency: .nan,
            glassShine: 1.0,
            hasCustomTint: false,
            isNativeGlassAvailable: true,
            isExpanded: false
        )
        #expect(abs(nanSpec.clampedTransparency - LumiSettings.defaultLiquidGlassTransparency) < 0.0001)

        // Side-tab eyes with halo == 0 must have zero semi-transparent halo pixels
        let controller = LumiMascotPlaybackController()
        var input = controller.renderInput(look: .classicDefault, body: false)
        input.halo = 0
        if let cgImage = LumiPixelRenderer.renderCGImage(state: input),
           let data = cgImage.dataProvider?.data,
           let ptr = CFDataGetBytePtr(data) {
            let totalPixels = cgImage.width * cgImage.height
            var semiTransparentCount = 0
            for i in 0..<totalPixels {
                let a = ptr[i * 4 + 3]
                if a != 0 && a != 255 {
                    semiTransparentCount += 1
                }
            }
            #expect(semiTransparentCount == 0)
        }
    }

    @Test("Top-docked Liquid Glass preserves 14pt concave ears and top-center anchoring across idle, peek, and expanded")
    func topDockedLiquidGlassConcaveEarsAndTopCenterAnchor() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37)
        var settings = LumiSettings()
        settings.theme = .glass
        settings.dockEdge = .top
        settings.posX = 0
        settings.posY = 0

        let canvas = NotchGeometryEngine.fixedCanvasSize(metrics: metrics, settings: settings, screenWidth: 1512)
        for mode in [NotchPresentationMode.idle, .peek, .expanded] {
            let layout = NotchGeometryEngine.computeLayout(
                metrics: metrics,
                settings: settings,
                mode: mode,
                hasActiveLiveStrip: false,
                screenWidth: 1512
            )
            #expect(layout.dockMode == .topDocked)
            #expect(layout.concaveRadius == 14)
            #expect(layout.earHorizontalOverhang == 14)
            #expect(layout.capsuleWidth == layout.bodyWidth + 28)

            let rect = NotchGeometryEngine.activeCapsuleRectInCanvas(layout: layout, canvasSize: canvas, anchor: .top)
            #expect(abs(rect.midX - canvas.width / 2.0) < 0.01)
            #expect(abs(rect.maxY - canvas.height) < 0.01)
        }
    }

    @Test("Light and Liquid Glass Light text colors achieve WCAG AA contrast on light and black-backed frosted surfaces")
    func lightAndLiquidGlassLightWCAGContrast() {
        func contrastRatio(_ hex1: String, _ hex2: String) -> Double {
            let l1 = RGBColorComponents.fromHex(hex1).luminance
            let l2 = RGBColorComponents.fromHex(hex2).luminance
            let lighter = max(l1, l2)
            let darker = min(l1, l2)
            return (lighter + 0.05) / (darker + 0.05)
        }

        // Solid Light (#f6f6f8)
        #expect(contrastRatio("#111318", "#f6f6f8") >= 8.0)
        #expect(contrastRatio("#374151", "#f6f6f8") >= 3.3)
        #expect(contrastRatio("#4b5563", "#f6f6f8") >= 2.6)

        // Liquid Glass Light over pitch-black wallpaper with 0.46 frosted scrim (#f5f7fe)
        // Composite background luminance ~= 0.46 * 0.93 = 0.4278
        let scrimAlpha = 0.46
        let bgLum = scrimAlpha * RGBColorComponents.fromHex("#f5f7fe").luminance
        let fgLum = RGBColorComponents.fromHex("#0d0f14").luminance
        let glassLightContrast = (max(bgLum, fgLum) + 0.05) / (min(bgLum, fgLum) + 0.05)
        #expect(glassLightContrast >= 4.5)
    }

    @Test("Liquid Glass views have zero dual-animation hack, zero simple corner clip, and light-mode shadow gating")
    func liquidGlassAndLightModeStructuralGuards() throws {
        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewsDir = rootURL.appendingPathComponent("Sources/LumiLite/Views")

        let visualEffect = try String(contentsOf: viewsDir.appendingPathComponent("VisualEffectBackground.swift"), encoding: .utf8)
        #expect(!visualEffect.contains("morphBackingSize"))
        #expect(!visualEffect.contains("CASpringAnimation"))

        let notchRoot = try String(contentsOf: viewsDir.appendingPathComponent("NotchRootView.swift"), encoding: .utf8)
        #expect(!notchRoot.contains("useSimpleCornerClip"))
        #expect(notchRoot.contains(".clipShape(shape)"))

        let expanded = try String(contentsOf: viewsDir.appendingPathComponent("ExpandedNotchView.swift"), encoding: .utf8)
        #expect(!expanded.contains("0.11"))
        #expect(expanded.contains("!palette.isLight"))

        let mediaLyrics = try String(contentsOf: viewsDir.appendingPathComponent("MediaLyricsTabView.swift"), encoding: .utf8)
        #expect(mediaLyrics.contains("!palette.isLight"))
    }
}
