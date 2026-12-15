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

    @Test("Light mode pill mascot eyes render high-contrast dark pixels instead of white")
    func lightModePillMascotEyesRenderHighContrastDarkPixels() throws {
        let controller = LumiMascotPlaybackController()

        func opaquePixelLuminances(of cgImage: CGImage) -> [Double] {
            guard let data = cgImage.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else {
                return []
            }
            let total = cgImage.width * cgImage.height
            var result: [Double] = []
            for i in 0..<total {
                let a = ptr[i * 4 + 3]
                if a == 255 {
                    let r = Double(ptr[i * 4]) / 255.0
                    let g = Double(ptr[i * 4 + 1]) / 255.0
                    let b = Double(ptr[i * 4 + 2]) / 255.0
                    result.append(RGBColorComponents(r: r, g: g, b: b).luminance)
                }
            }
            return result
        }

        // 1. Classic default (#ffffff) on Light mode -> dark charcoal (#17171c), zero white halo
        let lightInput = controller.renderInput(look: .classicDefault, body: false, isLightSurface: true)
        #expect(lightInput.inkHex == LumiPixelRenderer.lightSurfaceEyeInkHex)
        #expect(lightInput.halo == 0.0)
        let lightImg = try #require(LumiPixelRenderer.renderCGImage(state: lightInput))
        let lightLums = opaquePixelLuminances(of: lightImg)
        #expect(!lightLums.isEmpty)
        #expect(lightLums.allSatisfy { $0 < 0.25 })

        // 2. Liquid Glass Light (#0d0f14 fallback) -> dark ink, zero white pixels
        let glassLightInput = controller.renderInput(
            look: .classicDefault,
            body: false,
            isLightSurface: true,
            lightSurfaceInkHex: "#0d0f14"
        )
        #expect(glassLightInput.inkHex == "#0d0f14")
        let glassLightImg = try #require(LumiPixelRenderer.renderCGImage(state: glassLightInput))
        let glassLightLums = opaquePixelLuminances(of: glassLightImg)
        #expect(!glassLightLums.isEmpty)
        #expect(glassLightLums.allSatisfy { $0 < 0.20 })

        // 3. Bright pastel eye swatches on Light mode -> deepened to high-contrast shades (luminance <= 0.38)
        for hex in ["#ffe08a", "#9ad7ff", "#ffb3d1", "#b8f5c8"] {
            var pastelLook = LumiLook.classicDefault
            pastelLook.colorHex = hex
            let pastelInput = controller.renderInput(look: pastelLook, body: false, isLightSurface: true)
            let pastelImg = try #require(LumiPixelRenderer.renderCGImage(state: pastelInput))
            let pastelLums = opaquePixelLuminances(of: pastelImg)
            #expect(!pastelLums.isEmpty)
            #expect(pastelLums.allSatisfy { $0 <= 0.38 })
        }

        // 4. Dark mode preserves #ffffff white eyes
        let darkInput = controller.renderInput(look: .classicDefault, body: false, isLightSurface: false)
        #expect(darkInput.inkHex == "#ffffff")
        let darkImg = try #require(LumiPixelRenderer.renderCGImage(state: darkInput))
        let darkLums = opaquePixelLuminances(of: darkImg)
        #expect(!darkLums.isEmpty)
        #expect(darkLums.allSatisfy { $0 > 0.95 })

        // 5. Full-body mode on Light surface keeps #ffffff eyes inside the dark orb body
        let bodyLightInput = controller.renderInput(look: .classicDefault, body: true, isLightSurface: true)
        #expect(bodyLightInput.inkHex == "#ffffff")
    }
}
