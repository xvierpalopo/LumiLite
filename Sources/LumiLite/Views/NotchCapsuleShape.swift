import LumiLiteCore
import SwiftUI

/// Exact 1:1 SwiftUI Shape port of `Sw` from lumi-ui-spec.md §1.3 with strict corner clamping.
/// Keeps the 14 pt concave top ear radius constant across resting, peek, 34 pt strip, and expanded
/// states, clamped safely against actual width and height so no geometry fold or squash occurs.
/// Automatically switches to a clean full rounded rectangle when floating away from the top edge.
public struct NotchCapsuleShape: Shape {
    public var bottomCornerRadius: CGFloat
    public var concaveRadius: CGFloat
    public var dockMode: NotchDockMode

    public init(
        bottomCornerRadius: CGFloat,
        concaveRadius: CGFloat = 14,
        dockMode: NotchDockMode = .topDocked
    ) {
        self.bottomCornerRadius = bottomCornerRadius
        self.concaveRadius = concaveRadius
        self.dockMode = dockMode
    }

    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomCornerRadius, concaveRadius) }
        set {
            bottomCornerRadius = newValue.first
            concaveRadius = newValue.second
        }
    }

    public func path(in rect: CGRect) -> Path {
        guard rect.width > 0.5, rect.height > 0.5 else { return Path() }

        switch dockMode {
        case .topDocked:
            return topDockedPath(in: rect)
        case .floating:
            let c = max(0, min(bottomCornerRadius, rect.height * 0.5, rect.width * 0.5))
            return Path(roundedRect: rect, cornerRadius: c, style: .continuous)
        case .bottomDocked:
            return bottomDockedPath(in: rect)
        case .sideDocked(let side):
            return sideDockedPath(in: rect, isLeft: side < 0)
        }
    }

    private func topDockedPath(in rect: CGRect) -> Path {
        // Prioritize constant 14pt top concave ear radius, clamped safely against rect dimensions.
        let l = max(0, min(concaveRadius, rect.width * 0.25, rect.height * 0.5))
        let o = rect.minX + l
        let s = rect.maxX - l
        let bodyW = max(0, s - o)
        let c = max(0, min(bottomCornerRadius, max(0, rect.height - l), bodyW * 0.5))

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        if l > 0.01 {
            path.addArc(
                tangent1End: CGPoint(x: o, y: rect.minY),
                tangent2End: CGPoint(x: o, y: rect.minY + l),
                radius: l
            )
        } else {
            path.addLine(to: CGPoint(x: o, y: rect.minY))
        }

        path.addLine(to: CGPoint(x: o, y: rect.maxY - c))

        if c > 0.01 {
            path.addArc(
                tangent1End: CGPoint(x: o, y: rect.maxY),
                tangent2End: CGPoint(x: o + c, y: rect.maxY),
                radius: c
            )
            path.addLine(to: CGPoint(x: s - c, y: rect.maxY))
            path.addArc(
                tangent1End: CGPoint(x: s, y: rect.maxY),
                tangent2End: CGPoint(x: s, y: rect.maxY - c),
                radius: c
            )
        } else {
            path.addLine(to: CGPoint(x: o, y: rect.maxY))
            path.addLine(to: CGPoint(x: s, y: rect.maxY))
        }

        path.addLine(to: CGPoint(x: s, y: rect.minY + l))

        if l > 0.01 {
            path.addArc(
                tangent1End: CGPoint(x: s, y: rect.minY),
                tangent2End: CGPoint(x: rect.maxX, y: rect.minY),
                radius: l
            )
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }

        path.closeSubpath()
        return path
    }

    private func bottomDockedPath(in rect: CGRect) -> Path {
        let l = max(0, min(concaveRadius, rect.width * 0.25, rect.height * 0.5))
        let o = rect.minX + l
        let s = rect.maxX - l
        let bodyW = max(0, s - o)
        let c = max(0, min(bottomCornerRadius, max(0, rect.height - l), bodyW * 0.5))

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))

        if l > 0.01 {
            path.addArc(
                tangent1End: CGPoint(x: o, y: rect.maxY),
                tangent2End: CGPoint(x: o, y: rect.maxY - l),
                radius: l
            )
        } else {
            path.addLine(to: CGPoint(x: o, y: rect.maxY))
        }

        path.addLine(to: CGPoint(x: o, y: rect.minY + c))

        if c > 0.01 {
            path.addArc(
                tangent1End: CGPoint(x: o, y: rect.minY),
                tangent2End: CGPoint(x: o + c, y: rect.minY),
                radius: c
            )
            path.addLine(to: CGPoint(x: s - c, y: rect.minY))
            path.addArc(
                tangent1End: CGPoint(x: s, y: rect.minY),
                tangent2End: CGPoint(x: s, y: rect.minY + c),
                radius: c
            )
        } else {
            path.addLine(to: CGPoint(x: o, y: rect.minY))
            path.addLine(to: CGPoint(x: s, y: rect.minY))
        }

        path.addLine(to: CGPoint(x: s, y: rect.maxY - l))

        if l > 0.01 {
            path.addArc(
                tangent1End: CGPoint(x: s, y: rect.maxY),
                tangent2End: CGPoint(x: rect.maxX, y: rect.maxY),
                radius: l
            )
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }

        path.closeSubpath()
        return path
    }

    private func sideDockedPath(in rect: CGRect, isLeft: Bool) -> Path {
        let c = max(0, min(bottomCornerRadius, rect.height * 0.5, rect.width * 0.5))
        if isLeft {
            return UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: c,
                topTrailingRadius: c,
                style: .continuous
            ).path(in: rect)
        } else {
            return UnevenRoundedRectangle(
                topLeadingRadius: c,
                bottomLeadingRadius: c,
                bottomTrailingRadius: 0,
                topTrailingRadius: 0,
                style: .continuous
            ).path(in: rect)
        }
    }
}
