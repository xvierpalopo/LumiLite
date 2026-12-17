import LumiLiteCore
import Observation
import SwiftUI

/// Central power gate allowing NotchViewModel to freeze all EqualizerView timers (0 FPS)
/// when Smart Mode hides the pill or when the display sleeps / screen locks.
@MainActor
@Observable
public final class EqualizerPowerGate {
    public static let shared = EqualizerPowerGate()
    public var isSuppressed: Bool = false
    private init() {}
}

/// Native 3-style equalizer (`bars`, `wave`, `pulse`) matching lumi-ui-spec.md §2.3 & §4.1.
/// Power guardrail: strictly NO `.repeatForever` or `TimelineView`.
/// Uses a lifecycle-scoped timer ONLY while `isAnimating == true` and not suppressed, dropping to 0 FPS when paused/hidden.
public struct EqualizerView: View {
    public let style: EqualizerStyle
    public let color: Color
    public let isAnimating: Bool

    @State private var step: Int = 0
    @State private var timer: Timer?

    private var effectiveAnimating: Bool {
        isAnimating && !EqualizerPowerGate.shared.isSuppressed
    }

    private static let barPatterns: [[CGFloat]] = [
        [0.35, 0.88, 0.52, 0.72],
        [0.78, 0.42, 0.95, 0.38],
        [0.50, 0.96, 0.40, 0.84],
        [0.90, 0.56, 0.76, 0.45],
        [0.42, 0.74, 0.92, 0.62],
        [0.68, 0.36, 0.58, 0.94]
    ]

    public init(style: EqualizerStyle, color: Color, isAnimating: Bool) {
        self.style = style
        self.color = color
        self.isAnimating = isAnimating
    }

    public var body: some View {
        Group {
            switch style {
            case .bars:
                barsView
            case .wave:
                waveView
            case .pulse:
                pulseView
            }
        }
        .onAppear { reconcileTimer() }
        .onChange(of: effectiveAnimating) { _, _ in reconcileTimer() }
        .onDisappear { stopTimer() }
    }

    private var barsView: some View {
        let heights = effectiveAnimating
            ? Self.barPatterns[step % Self.barPatterns.count]
            : [0.25, 0.25, 0.25, 0.25]

        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(color)
                    .frame(width: 2.5, height: max(3, 14 * heights[idx]))
            }
        }
        .frame(width: 16, height: 14, alignment: .bottom)
        .animation(.easeInOut(duration: 0.16), value: step)
    }

    private var waveView: some View {
        // Monotonic phase avoids backwards jump every 8 steps when wrapping mod 8.
        let phase = effectiveAnimating ? Double(step) * (.pi / 4.0) : 0
        return WavePath(phase: phase, amplitude: effectiveAnimating ? 4.2 : 0.6)
            .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            .frame(width: 22, height: 14)
            .animation(.easeInOut(duration: 0.16), value: step)
    }

    private var pulseView: some View {
        let activeIdx = step % 3
        return HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { idx in
                let active = effectiveAnimating && idx == activeIdx
                Circle()
                    .fill(color.opacity(active ? 1.0 : 0.45))
                    .frame(width: 4.5, height: 4.5)
                    .offset(y: active ? -2.5 : 0)
            }
        }
        .frame(height: 14)
        .animation(.easeInOut(duration: 0.16), value: step)
    }

    private func reconcileTimer() {
        guard effectiveAnimating else {
            stopTimer()
            return
        }
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.18, repeats: true) { _ in
            Task { @MainActor in
                step &+= 1
            }
        }
        t.tolerance = 0.04
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

private struct WavePath: Shape {
    var phase: Double
    var amplitude: CGFloat

    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let midY = rect.midY
        let steps = 16
        for i in 0...steps {
            let x = rect.minX + (CGFloat(i) / CGFloat(steps)) * rect.width
            let t = (Double(i) / Double(steps)) * .pi * 2.0 + phase
            let y = midY + CGFloat(sin(t)) * amplitude
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}
