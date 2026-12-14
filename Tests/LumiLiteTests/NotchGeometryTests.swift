import CoreGraphics
import Foundation
import Testing
@testable import LumiLiteCore

@Suite("NotchGeometry & LyricsSync")
@MainActor
struct NotchGeometryTests {
    @Test("Physical notch resting pill uses notchWidth + 136 and notchHeight + 2 with 14pt concave ears")
    func physicalNotchRestingPillDimensions() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 32)
        let settings = LumiSettings()

        let layout = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .idle,
            hasActiveLiveStrip: false,
            liveText: "",
            isTimerRunning: false,
            hasLumi: true
        )

        #expect(layout.isPhysicalNotchIdle)
        #expect(!layout.hasLiveStrip)
        #expect(layout.bodyWidth == CGFloat(196 + 136))
        #expect(layout.bodyHeight == 34)
        #expect(layout.cornerRadius == 13)
        #expect(layout.concaveRadius == 14)
        #expect(layout.contentTop == 0)
        #expect(layout.capsuleWidth == layout.bodyWidth + 28)
    }

    @Test("Active music/lyrics strip extends 34pt below physical notch as one unified capsule")
    func activeMusicLiveLyricsStripBelowNotch() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37)
        let settings = LumiSettings()

        let layout = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .idle,
            hasActiveLiveStrip: true,
            liveText: "Is this the real life? Is this just fantasy?",
            isTimerRunning: false,
            hasLumi: true
        )

        #expect(!layout.isPhysicalNotchIdle)
        #expect(layout.hasLiveStrip)
        #expect(layout.contentTop == 37)
        #expect(layout.bodyHeight == CGFloat(37 + 34))
        #expect(layout.cornerRadius == 13)
        #expect(layout.concaveRadius == 14)
        #expect(layout.bodyWidth >= 236)
    }

    @Test("Hover peek mode uses 40pt strip height and 16pt corner radius")
    func hoverPeekDimensions() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 32)
        let settings = LumiSettings()

        let layout = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .peek,
            hasActiveLiveStrip: false,
            liveText: "",
            isTimerRunning: false,
            hasLumi: true
        )

        #expect(layout.contentTop == 32)
        #expect(layout.bodyHeight == CGFloat(32 + 40))
        #expect(layout.bodyWidth == 300)
        #expect(layout.cornerRadius == 16)
    }

    @Test("System alert HUD dimensions match volume, now playing, and general specs")
    func alertHUDDimensions() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 32)
        let settings = LumiSettings()

        let vol = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .alert(.volume(level: 0.5, isMuted: false)),
            hasActiveLiveStrip: false
        )
        #expect(vol.bodyWidth == 290)
        #expect(vol.bodyHeight == CGFloat(32 + 40))
        #expect(vol.cornerRadius == 16)

        let np = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .alert(.nowPlaying(title: "Yellow", artist: "Coldplay")),
            hasActiveLiveStrip: false
        )
        #expect(np.bodyWidth == 360)
        #expect(np.bodyHeight == CGFloat(32 + 56))
        #expect(np.cornerRadius == 24)

        let batt = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .alert(.battery(percentage: 80, isCharging: true, isPluggedIn: true, isLow: false)),
            hasActiveLiveStrip: false
        )
        #expect(batt.bodyWidth == 340)
        #expect(batt.bodyHeight == CGFloat(32 + 48))
        #expect(batt.cornerRadius == 22)
    }

    @Test("Expanded panel uses macOS default 480x304 with 32pt bottom radius and respects Size sliders")
    func expandedPanelDefaultAndCustomDimensions() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 32)
        var settings = LumiSettings()

        let defaultExpanded = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .expanded,
            hasActiveLiveStrip: false
        )
        #expect(defaultExpanded.bodyWidth == 480)
        #expect(defaultExpanded.bodyHeight == CGFloat(304 + 32))
        #expect(defaultExpanded.cornerRadius == 32)
        #expect(defaultExpanded.concaveRadius == 14)

        settings.cardW = 420
        settings.cardH = 380
        settings.scale = 1.2
        let customExpanded = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .expanded,
            hasActiveLiveStrip: false
        )
        #expect(customExpanded.bodyWidth == 420)
        #expect(abs(customExpanded.bodyHeight - (380 + 32 / 1.2)) < 0.01)
        #expect(customExpanded.scale == 1.2)
    }

    @Test("Lyrics sync timer runs when Playing in compact or expanded mode, and stops when Paused/Stopped/Disabled")
    func lyricsSyncTimerLifecycle() {
        let monitor = NowPlayingMonitor()
        let track = NowPlayingTrack(title: "Yellow", artist: "Coldplay", duration: 240, source: .spotify)
        let lines = LRCParser.parse("[00:05.00]Look at the stars\n[00:12.00]Look how they shine for you")
        let loaded = LyricsLoadState.loaded(
            LyricsResult(trackName: "Yellow", artistName: "Coldplay", duration: 240, syncedLines: lines, plainLyrics: nil)
        )

        // Playing while collapsed (compact 34pt live lyrics strip): timer MUST run!
        monitor.isExpanded = false
        monitor.isLyricsSyncEnabled = true
        monitor.lyricOffsetSeconds = 0.35
        monitor.applyStateForTesting(
            state: NowPlayingState(track: track, playbackState: .playing, anchorPosition: 5.0),
            lyrics: loaded
        )
        #expect(monitor.hasActiveSyncTimer)
        #expect(monitor.activeLyricLine?.text == "Look at the stars")

        // Paused: timer MUST stop immediately!
        monitor.applyStateForTesting(
            state: NowPlayingState(track: track, playbackState: .paused, anchorPosition: 5.0),
            lyrics: loaded
        )
        #expect(!monitor.hasActiveSyncTimer)

        // Playing again, then lyrics sync disabled: timer MUST stop!
        monitor.applyStateForTesting(
            state: NowPlayingState(track: track, playbackState: .playing, anchorPosition: 12.0),
            lyrics: loaded
        )
        #expect(monitor.hasActiveSyncTimer)
        #expect(monitor.activeLyricLine?.text == "Look how they shine for you")

        monitor.isLyricsSyncEnabled = false
        #expect(!monitor.hasActiveSyncTimer)
    }

    @Test("Lyric strip width is bounded to safe max width and never stretches unboundedly")
    func lyricStripSafeMaxWidthBounds() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37)
        let settings = LumiSettings()
        let veryLongLyric = String(repeating: "A very long synced lyric line that would otherwise overflow the macOS menu bar ", count: 4)

        let layout = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .idle,
            hasActiveLiveStrip: true,
            liveText: veryLongLyric,
            isTimerRunning: true,
            hasLumi: true,
            screenWidth: 1512
        )

        let safeMax = NotchGeometryEngine.safeMaxLiveStripWidth(screenWidth: 1512, notchWidth: 196, scale: 1.0)
        #expect(safeMax <= NotchGeometryEngine.maxLiveStripBodyWidth)
        #expect(layout.bodyWidth <= safeMax)
        #expect(layout.bodyWidth <= 420)

        // Smaller display (e.g. 1280pt wide) keeps even tighter safe width
        let compactSafeMax = NotchGeometryEngine.safeMaxLiveStripWidth(screenWidth: 1280, notchWidth: 196, scale: 1.2)
        let compactLayout = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .idle,
            hasActiveLiveStrip: true,
            liveText: veryLongLyric,
            screenWidth: 1280
        )
        #expect(compactSafeMax <= 420)
        #expect(compactLayout.bodyWidth <= 420)
    }

    @Test("Fixed canvas stays constant while active capsule remains symmetrically centered")
    func fixedCanvasCenteringAndClickThroughRect() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37)
        let settings = LumiSettings()
        let canvas = NotchGeometryEngine.fixedCanvasSize(metrics: metrics, settings: settings, screenWidth: 1512)

        let shortLayout = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .idle,
            hasActiveLiveStrip: true,
            liveText: "Hello",
            screenWidth: 1512
        )
        let longLayout = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .idle,
            hasActiveLiveStrip: true,
            liveText: "Look at the stars, look how they shine for you and everything you do",
            screenWidth: 1512
        )

        let shortRect = NotchGeometryEngine.activeCapsuleRectInCanvas(layout: shortLayout, canvasSize: canvas, anchor: .top)
        let longRect = NotchGeometryEngine.activeCapsuleRectInCanvas(layout: longLayout, canvasSize: canvas, anchor: .top)

        // Both capsules share exact horizontal center of the fixed canvas (zero right-drift!)
        #expect(abs(shortRect.midX - canvas.width / 2.0) < 0.01)
        #expect(abs(longRect.midX - canvas.width / 2.0) < 0.01)
        #expect(abs(shortRect.maxY - canvas.height) < 0.01)
        #expect(abs(longRect.maxY - canvas.height) < 0.01)
    }

    @Test("Free drag clamps to visibleFrame and snaps magnetically within 24pt of notch")
    func dragRepositionClampingAndMagneticSnap() {
        let screenFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleFrame = CGRect(x: 0, y: 40, width: 1512, height: 905) // 37pt menu bar, 40pt dock
        let capsuleSize = CGSize(width: 300, height: 40)

        // Within 24pt of notch -> magnetic snap to (0, 0)
        let snapped = NotchGeometryEngine.reposition(
            rawPosX: 14,
            rawPosY: 16,
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        #expect(snapped.snappedToNotch)
        #expect(snapped.posX == 0)
        #expect(snapped.posY == 0)

        // Beyond 24pt -> detached floating mode
        let detached = NotchGeometryEngine.reposition(
            rawPosX: 200,
            rawPosY: 120,
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        #expect(!detached.snappedToNotch)
        #expect(detached.posX == 200)
        #expect(detached.posY == 120)

        var floatingSettings = LumiSettings()
        floatingSettings.posX = detached.posX
        floatingSettings.posY = detached.posY
        #expect(NotchGeometryEngine.dockMode(for: floatingSettings) == .floating)

        // Extreme off-screen drag clamps strictly inside visibleFrame
        let farRightBottom = NotchGeometryEngine.reposition(
            rawPosX: 5000,
            rawPosY: 5000,
            capsuleSize: capsuleSize,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )
        let maxAllowedPosX = (visibleFrame.maxX - capsuleSize.width / 2.0) - screenFrame.midX
        let maxAllowedPosY = screenFrame.maxY - visibleFrame.minY - capsuleSize.height
        #expect(farRightBottom.posX <= Double(maxAllowedPosX.rounded()) + 0.5)
        #expect(farRightBottom.posY <= Double(maxAllowedPosY.rounded()) + 0.5)

        // Resolution shrink clamps stored position back on-screen
        let smallerScreen = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let smallerVisible = CGRect(x: 0, y: 30, width: 1024, height: 714)
        let clampedStored = NotchGeometryEngine.clampStoredPosition(
            posX: 700,
            posY: 850,
            capsuleSize: capsuleSize,
            screenFrame: smallerScreen,
            visibleFrame: smallerVisible
        )
        let smallMaxX = (smallerVisible.maxX - capsuleSize.width / 2.0) - smallerScreen.midX
        let smallMaxY = smallerScreen.maxY - smallerVisible.minY - capsuleSize.height
        #expect(clampedStored.posX <= Double(smallMaxX.rounded()) + 0.5)
        #expect(clampedStored.posY <= Double(smallMaxY.rounded()) + 0.5)
    }

    @Test("Deadline alert cards use 420x176 for cinematic lock-in/thinking and 392x96 for standard or calm")
    func deadlineAlertCardDimensions() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 32)
        var settings = LumiSettings()

        let lockIn = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .alert(.lumiDeadline(DeadlineAlertState.sample(for: .due1h))),
            hasActiveLiveStrip: false
        )
        #expect(lockIn.bodyWidth == NotchGeometryEngine.cinematicDeadlineCardSize.width)
        #expect(lockIn.bodyHeight == NotchGeometryEngine.cinematicDeadlineCardSize.height + 32)
        #expect(lockIn.cornerRadius == 30)

        let overdue = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .alert(.lumiDeadline(DeadlineAlertState.sample(for: .overdue))),
            hasActiveLiveStrip: false
        )
        #expect(overdue.bodyWidth == NotchGeometryEngine.standardDeadlineCardSize.width)
        #expect(overdue.bodyHeight == NotchGeometryEngine.standardDeadlineCardSize.height + 32)
        #expect(overdue.cornerRadius == 28)

        // Calm mode falls back cinematic due1h to standard 392x96 card
        settings.lumiCalm = true
        let calmLockIn = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: settings,
            mode: .alert(.lumiDeadline(DeadlineAlertState.sample(for: .due1h))),
            hasActiveLiveStrip: false
        )
        #expect(calmLockIn.bodyWidth == NotchGeometryEngine.standardDeadlineCardSize.width)
        #expect(calmLockIn.bodyHeight == NotchGeometryEngine.standardDeadlineCardSize.height + 32)
    }

    @Test("All deadline alert tiers fit contentTop plus full card height across pill scales 0.8 to 1.2")
    func allDeadlineAlertTiersFitContentTopAndCardHeightAcrossScales() {
        let displays: [NotchHardwareMetrics] = [
            NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37),
            NotchHardwareMetrics(hasHardwareNotch: false, notchWidth: 192, notchHeight: 32)
        ]
        let scales: [Double] = [0.8, 0.9, 1.0, 1.1, 1.2]

        for metrics in displays {
            for isCalm in [false, true] {
                for scale in scales {
                    var settings = LumiSettings()
                    settings.scale = scale
                    settings.lumiCalm = isCalm
                    let canvas = NotchGeometryEngine.fixedCanvasSize(
                        metrics: metrics,
                        settings: settings,
                        screenWidth: 1512
                    )

                    for tier in DeadlineUrgencyTier.allCases {
                        let sample = DeadlineAlertState.sample(for: tier)
                        let layout = NotchGeometryEngine.computeLayout(
                            metrics: metrics,
                            settings: settings,
                            mode: .alert(.lumiDeadline(sample)),
                            hasActiveLiveStrip: false,
                            screenWidth: 1512
                        )
                        let expectedCard = NotchGeometryEngine.deadlineCardSize(for: sample.tier, isCalm: isCalm)
                        let rect = NotchGeometryEngine.activeCapsuleRectInCanvas(
                            layout: layout,
                            canvasSize: canvas,
                            anchor: .top
                        )

                        #expect(layout.bodyWidth >= expectedCard.width)
                        #expect(layout.bodyHeight >= layout.contentTop + expectedCard.height)
                        if metrics.hasHardwareNotch {
                            #expect(abs(layout.contentTop * layout.scale - metrics.notchHeight) < 0.01)
                        } else {
                            #expect(layout.contentTop == 0)
                        }
                        #expect(rect.height >= (layout.contentTop + expectedCard.height) * layout.scale - 0.01)
                        #expect(rect.width <= canvas.width + 0.01)
                        #expect(rect.height <= canvas.height + 0.01)
                    }
                }
            }
        }
    }

    @Test("Transition idle to deadlineAlert to idle restores valid non-zero resting pill geometry")
    func idleToDeadlineAlertToIdleRestoresValidRestingPillGeometry() {
        let displays: [NotchHardwareMetrics] = [
            NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37),
            NotchHardwareMetrics(hasHardwareNotch: false, notchWidth: 192, notchHeight: 32)
        ]

        for metrics in displays {
            for scale in [0.8, 1.0, 1.2] {
                var settings = LumiSettings()
                settings.scale = scale
                let canvas = NotchGeometryEngine.fixedCanvasSize(
                    metrics: metrics,
                    settings: settings,
                    screenWidth: 1512
                )

                let initialIdle = NotchGeometryEngine.computeLayout(
                    metrics: metrics,
                    settings: settings,
                    mode: .idle,
                    hasActiveLiveStrip: false,
                    screenWidth: 1512
                )
                let initialRect = NotchGeometryEngine.activeCapsuleRectInCanvas(
                    layout: initialIdle,
                    canvasSize: canvas,
                    anchor: .top
                )

                let alertModes: [NotchPresentationMode] = [
                    .alert(.lumiDeadline(DeadlineAlertState.sample(for: .due1h))),
                    .alert(.lumiDeadline(DeadlineAlertState.sample(for: .due6h))),
                    .alert(.lumiDeadline(DeadlineAlertState.sample(for: .overdue)))
                ]
                for mode in alertModes {
                    let alertLayout = NotchGeometryEngine.computeLayout(
                        metrics: metrics,
                        settings: settings,
                        mode: mode,
                        hasActiveLiveStrip: false,
                        screenWidth: 1512
                    )
                    let alertRect = NotchGeometryEngine.activeCapsuleRectInCanvas(
                        layout: alertLayout,
                        canvasSize: canvas,
                        anchor: .top
                    )
                    #expect(alertRect.width > 0)
                    #expect(alertRect.height > initialRect.height)
                }

                let restoredIdle = NotchGeometryEngine.computeLayout(
                    metrics: metrics,
                    settings: settings,
                    mode: .idle,
                    hasActiveLiveStrip: false,
                    screenWidth: 1512
                )
                let restoredRect = NotchGeometryEngine.activeCapsuleRectInCanvas(
                    layout: restoredIdle,
                    canvasSize: canvas,
                    anchor: .top
                )

                #expect(restoredIdle == initialIdle)
                #expect(restoredIdle.bodyWidth > 0)
                #expect(restoredIdle.bodyHeight >= 34)
                #expect(restoredRect == initialRect)
                #expect(restoredRect.width > 0)
                #expect(restoredRect.height > 0)
                #expect(abs(restoredRect.midX - canvas.width / 2.0) < 0.01)
                #expect(abs(restoredRect.maxY - canvas.height) < 0.01)
            }
        }
    }

    @Test("Top-docked fixedCanvasFrame pins flush to screenFrame.maxY rather than visibleFrame.maxY")
    func topDockedFixedCanvasPinsToScreenTop() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 185, notchHeight: 32)
        let settings = LumiSettings()
        // Negative-origin secondary notched screen (e.g. built-in MacBook display beside external monitor)
        let screenFrame = CGRect(x: -1512, y: -262, width: 1512, height: 982)
        let visibleFrame = CGRect(x: -1512, y: -262, width: 1512, height: 949)

        let canvasFrame = NotchGeometryEngine.fixedCanvasFrame(
            metrics: metrics,
            settings: settings,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame
        )

        #expect(abs(canvasFrame.maxY - screenFrame.maxY) < 0.01)
        #expect(canvasFrame.maxY > visibleFrame.maxY)
        #expect(abs(canvasFrame.midX - screenFrame.midX) < 0.5)
    }

    @Test("Physical notch resting pill stays active at minimum scale and offset idle pill clears notch")
    func physicalNotchRestingPillScaleAndOffsetSafeguards() {
        let metrics = NotchHardwareMetrics(hasHardwareNotch: true, notchWidth: 196, notchHeight: 37)
        var scaledSettings = LumiSettings()
        scaledSettings.scale = 0.8

        let scaledIdle = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: scaledSettings,
            mode: .idle,
            hasActiveLiveStrip: false
        )
        #expect(scaledIdle.isPhysicalNotchIdle)
        #expect(abs(scaledIdle.bodyWidth - (196.0 / 0.8 + 136.0)) < 0.01)
        #expect(abs(scaledIdle.bodyHeight - (37.0 / 0.8 + 2.0)) < 0.01)

        // Slightly offset horizontally near the notch must extend contentTop below the notch
        var offsetSettings = LumiSettings()
        offsetSettings.posX = 20
        offsetSettings.posY = 0
        let offsetIdle = NotchGeometryEngine.computeLayout(
            metrics: metrics,
            settings: offsetSettings,
            mode: .idle,
            hasActiveLiveStrip: false
        )
        #expect(!offsetIdle.isPhysicalNotchIdle)
        #expect(offsetIdle.contentTop == 37)
        #expect(offsetIdle.bodyHeight == CGFloat(34 + 37))
        #expect(offsetIdle.bodyWidth >= CGFloat(196 + 32))
    }
}
