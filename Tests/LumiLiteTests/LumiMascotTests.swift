import CoreGraphics
import Foundation
import Testing
@testable import LumiLiteCore

@Suite("LumiMascot & DeadlineStateMachine")
@MainActor
struct LumiMascotTests {
    @Test("DeadlineUrgencyTier maps time remaining and submission state 1:1 with Lumi.app thresholds")
    func deadlineUrgencyThresholdMapping() {
        #expect(DeadlineUrgencyTier.from(timeRemaining: -10, isSubmitted: false) == .overdue)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 0, isSubmitted: false) == .overdue)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 3600, isSubmitted: false) == .due1h)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 3 * 3600, isSubmitted: false) == .due3h)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 6 * 3600, isSubmitted: false) == .due6h)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 12 * 3600, isSubmitted: false) == .due12h)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 24 * 3600, isSubmitted: false) == .due24h)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 48 * 3600, isSubmitted: false) == .due2d)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 72 * 3600, isSubmitted: false) == .due3d)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 120 * 3600, isSubmitted: false) == .none)
        #expect(DeadlineUrgencyTier.from(timeRemaining: 3600, isSubmitted: true) == .submitted)

        // Calm mode maps due6h/due3h/due1h to due12h
        #expect(DeadlineUrgencyTier.due1h.effectiveMood(isCalm: false) == .due1h)
        #expect(DeadlineUrgencyTier.due1h.effectiveMood(isCalm: true) == .due12h)
        #expect(DeadlineUrgencyTier.due6h.effectiveMood(isCalm: true) == .due12h)
        #expect(DeadlineUrgencyTier.due1h.usesLockInCard(isCalm: false))
        #expect(!DeadlineUrgencyTier.due1h.usesLockInCard(isCalm: true))
        #expect(DeadlineUrgencyTier.due6h.usesThinkingCard(isCalm: false))
        #expect(!DeadlineUrgencyTier.due6h.usesThinkingCard(isCalm: true))
    }

    @Test("Mascot animation timer runs ONLY when visible and active, and stops immediately when idle or hidden")
    func mascotPlaybackTimerLifecycle() {
        let controller = LumiMascotPlaybackController()

        // Initially hidden and idle: ZERO timer
        #expect(!controller.hasActiveAnimationTimer)
        #expect(!controller.shouldAnimate)

        // Visible + idle: STILL ZERO timer (zero idle render loop!)
        controller.setVisible(true)
        #expect(!controller.hasActiveAnimationTimer)
        #expect(!controller.shouldAnimate)

        // Trigger active deadline state while visible -> 12.5 FPS timer starts
        controller.play(mood: .due1h)
        #expect(controller.shouldAnimate)
        #expect(controller.hasActiveAnimationTimer)

        // Hide mascot -> timer stops immediately
        controller.setVisible(false)
        #expect(!controller.shouldAnimate)
        #expect(!controller.hasActiveAnimationTimer)

        // Show again -> resumes active mood timer
        controller.setVisible(true)
        #expect(controller.hasActiveAnimationTimer)

        // Return to idle -> timer stops immediately
        controller.stopToIdle()
        #expect(controller.mood == .idle)
        #expect(controller.act == nil)
        #expect(!controller.hasActiveAnimationTimer)

        // Play full-body act (chase firefly) -> timer starts, stops on stopToIdle
        controller.play(act: .chase)
        #expect(controller.hasActiveAnimationTimer)
        controller.stopToIdle()
        #expect(!controller.hasActiveAnimationTimer)
    }

    @Test("Deadline alert transition idle -> Lock-In / Thinking / standard -> idle stops mascot timer completely")
    func deadlineAlertToIdleStopsAnimationTimerCompletely() {
        let controller = LumiMascotPlaybackController(isCalm: false)
        controller.setVisible(true)
        #expect(!controller.hasActiveAnimationTimer)
        #expect(controller.mood == .idle)

        for tier: DeadlineUrgencyTier in [.due1h, .due3h, .due6h, .overdue, .submitted] {
            controller.play(mood: tier.effectiveMood(isCalm: false), autoResetAfter: 5.2)
            #expect(controller.shouldAnimate)
            #expect(controller.hasActiveAnimationTimer)

            controller.stopToIdle()
            #expect(controller.mood == .idle)
            #expect(controller.act == nil)
            #expect(!controller.shouldAnimate)
            #expect(!controller.hasActiveAnimationTimer)
        }

        // Hiding during an active alert also stops the 12.5 FPS timer immediately
        controller.play(mood: .due1h, autoResetAfter: 6.5)
        #expect(controller.hasActiveAnimationTimer)
        controller.setVisible(false)
        #expect(!controller.hasActiveAnimationTimer)
        controller.stopToIdle()
        #expect(controller.mood == .idle)
        #expect(!controller.hasActiveAnimationTimer)
    }

    @Test("Procedural pixel renderer produces sharp 40x36 CGImage across deadline moods and acts")
    func pixelRendererOutputValidity() {
        let controller = LumiMascotPlaybackController()
        let look = LumiLook.classicDefault

        for mood: LumiMascotMood in [.idle, .hello, .due24h, .due6h, .due1h, .overdue, .submitted, .allClear] {
            controller.play(mood: mood)
            let bodyInput = controller.renderInput(look: look, body: true)
            let bodyImg = LumiPixelRenderer.renderCGImage(state: bodyInput)
            #expect(bodyImg != nil)
            #expect(bodyImg?.width == LumiPixelRenderer.gridWidth)
            #expect(bodyImg?.height == LumiPixelRenderer.gridHeight)

            let pillInput = controller.renderInput(look: look, body: false)
            let pillImg = LumiPixelRenderer.renderCGImage(state: pillInput)
            #expect(pillImg != nil)
            #expect(pillImg?.width == 40)
            #expect(pillImg?.height == 36)
        }

        controller.play(act: .twirl)
        let actImg = LumiPixelRenderer.renderCGImage(state: controller.renderInput(look: look, body: true))
        #expect(actImg != nil)
        controller.stopToIdle()
        #expect(!controller.hasActiveAnimationTimer)
    }

    @Test("LumiSettings decodes legacy JSON missing hoverPeek and lyricOverflowMarquee with true defaults")
    func settingsBackwardCompatibleDecoding() throws {
        let legacyJSON = ##"{"theme":"dark","accentHex":"#4ade80"}"##.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(LumiSettings.self, from: legacyJSON)
        #expect(decoded.hoverPeek == true)
        #expect(decoded.lyricOverflowMarquee == true)
        #expect(decoded.theme == .dark)
        #expect(decoded.accentHex == "#4ade80")
    }
}
