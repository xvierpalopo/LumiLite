import LumiLiteCore
import SwiftUI

/// Implements all 10 page transition variants from lumi-ui-spec.md §2.5 & §4.1
/// using native SwiftUI / CoreAnimation transitions (120 FPS ProMotion).
public enum TabTransitions {
    public static func transition(for style: TabAnimationStyle, direction: Int) -> AnyTransition {
        let forward = direction >= 0

        switch style {
        case .fade:
            return .opacity

        case .slide:
            return .asymmetric(
                insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)
            )

        case .liquid:
            return .asymmetric(
                insertion: .offset(x: forward ? 32 : -32).combined(with: .scale(scale: 0.94)).combined(with: .opacity),
                removal: .offset(x: forward ? -24 : 24).combined(with: .scale(scale: 1.04)).combined(with: .opacity)
            )

        case .zoom:
            return .asymmetric(
                insertion: .scale(scale: 0.90).combined(with: .opacity),
                removal: .scale(scale: 1.06).combined(with: .opacity)
            )

        case .stack:
            return .asymmetric(
                insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                removal: .scale(scale: 0.93).combined(with: .opacity)
            )

        case .flip:
            return .asymmetric(
                insertion: .modifier(
                    active: FlipTransitionModifier(angle: forward ? 26 : -26, opacity: 0),
                    identity: FlipTransitionModifier(angle: 0, opacity: 1)
                ),
                removal: .modifier(
                    active: FlipTransitionModifier(angle: forward ? -26 : 26, opacity: 0),
                    identity: FlipTransitionModifier(angle: 0, opacity: 1)
                )
            )

        case .blur:
            return .modifier(
                active: BlurTransitionModifier(radius: 8, opacity: 0),
                identity: BlurTransitionModifier(radius: 0, opacity: 1)
            )

        case .rise:
            return .asymmetric(
                insertion: .offset(y: 18).combined(with: .opacity),
                removal: .offset(y: -12).combined(with: .opacity)
            )

        case .morph:
            return .modifier(
                active: MorphTransitionModifier(scale: 0.95, yOffset: 6, blur: 4, opacity: 0),
                identity: MorphTransitionModifier(scale: 1.0, yOffset: 0, blur: 0, opacity: 1)
            )

        case .elastic:
            return .asymmetric(
                insertion: .offset(x: forward ? 52 : -52).combined(with: .scale(scale: 0.96)).combined(with: .opacity),
                removal: .offset(x: forward ? -42 : 42).combined(with: .opacity)
            )
        }
    }

    public static func animation(for style: TabAnimationStyle) -> Animation {
        switch style {
        case .fade:
            return .easeInOut(duration: 0.20)
        case .slide:
            return .spring(response: 0.28, dampingFraction: 0.86)
        case .liquid:
            return .interpolatingSpring(mass: 0.85, stiffness: 320, damping: 24)
        case .zoom:
            return .spring(response: 0.26, dampingFraction: 0.84)
        case .stack:
            return .spring(response: 0.30, dampingFraction: 0.88)
        case .flip:
            return .spring(response: 0.34, dampingFraction: 0.82)
        case .blur:
            return .easeInOut(duration: 0.24)
        case .rise:
            return .spring(response: 0.28, dampingFraction: 0.84)
        case .morph:
            return .spring(response: 0.30, dampingFraction: 0.82)
        case .elastic:
            return .interpolatingSpring(mass: 0.85, stiffness: 380, damping: 22)
        }
    }
}

private struct BlurTransitionModifier: ViewModifier {
    let radius: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .blur(radius: radius)
            .opacity(opacity)
    }
}

private struct FlipTransitionModifier: ViewModifier {
    let angle: Double
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
            .opacity(opacity)
    }
}

private struct MorphTransitionModifier: ViewModifier {
    let scale: CGFloat
    let yOffset: CGFloat
    let blur: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: .top)
            .offset(y: yOffset)
            .blur(radius: blur)
            .opacity(opacity)
    }
}
