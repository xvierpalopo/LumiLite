import AppKit
import LumiLiteCore
import SwiftUI

public final class PassThroughVisualEffectView: NSVisualEffectView {
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

public struct VisualEffectBackground: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    public func makeNSView(context: Context) -> PassThroughVisualEffectView {
        let view = PassThroughVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    public func updateNSView(_ nsView: PassThroughVisualEffectView, context: Context) {
        if nsView.material != material {
            nsView.material = material
        }
        if nsView.blendingMode != blendingMode {
            nsView.blendingMode = blendingMode
        }
    }
}

// MARK: - Liquid Glass Backdrop (120 FPS GPU-Composited CABackdropLayer)

/// Clean flipped, click-through host around `PassThroughVisualEffectView`.
/// Relies on SwiftUI's single animation pipeline and `.clipShape(NotchCapsuleShape)`
/// so concave ears, hover/expand/collapse morphs, and backing blur stay 100% synchronized
/// with zero AppKit/SwiftUI dual-animation conflict and zero rectangular bezel leak.
public final class LiquidGlassHostNSView: NSView {
    public let fallbackView: PassThroughVisualEffectView

    fileprivate var cachedIsLight: Bool?
    fileprivate var cachedFallbackMaterial: NSVisualEffectView.Material?
    fileprivate var cachedFallbackAlpha: CGFloat?

    private var lastAppliedBounds: CGRect = .zero

    public override var isFlipped: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override init(frame frameRect: NSRect) {
        let effect = PassThroughVisualEffectView(frame: frameRect)
        effect.wantsLayer = true
        effect.blendingMode = .behindWindow
        effect.state = .active
        self.fallbackView = effect

        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(effect)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layout() {
        super.layout()
        let frameChanged = abs(bounds.width - lastAppliedBounds.width) > 0.25
            || abs(bounds.height - lastAppliedBounds.height) > 0.25
        guard frameChanged else { return }
        lastAppliedBounds = bounds

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fallbackView.frame = bounds
        CATransaction.commit()
    }
}

public struct LiquidGlassBackdropView: NSViewRepresentable {
    public static var isNativeLiquidGlassAvailable: Bool {
        NSClassFromString("NSGlassEffectView") != nil
    }

    public let isLight: Bool
    public let usesClearFallbackMaterial: Bool
    public let fallbackBackdropAlpha: CGFloat

    public init(
        isLight: Bool,
        usesClearFallbackMaterial: Bool = true,
        fallbackBackdropAlpha: CGFloat = 1.0
    ) {
        self.isLight = isLight
        self.usesClearFallbackMaterial = usesClearFallbackMaterial
        self.fallbackBackdropAlpha = fallbackBackdropAlpha
    }

    public func makeNSView(context: Context) -> LiquidGlassHostNSView {
        let host = LiquidGlassHostNSView(frame: .zero)
        updateNSView(host, context: context)
        return host
    }

    public func updateNSView(_ nsView: LiquidGlassHostNSView, context: Context) {
        let appearanceChanged = nsView.cachedIsLight != isLight
        if appearanceChanged {
            nsView.cachedIsLight = isLight
            let targetAppearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
            if nsView.fallbackView.appearance != targetAppearance {
                nsView.fallbackView.appearance = targetAppearance
            }
        }

        let desiredMaterial: NSVisualEffectView.Material = usesClearFallbackMaterial
            ? .underWindowBackground
            : (isLight ? .popover : .hudWindow)
        if nsView.cachedFallbackMaterial != desiredMaterial {
            nsView.cachedFallbackMaterial = desiredMaterial
            nsView.fallbackView.material = desiredMaterial
        }
        if nsView.fallbackView.blendingMode != .behindWindow {
            nsView.fallbackView.blendingMode = .behindWindow
        }
        if nsView.fallbackView.state != .active {
            nsView.fallbackView.state = .active
        }
        if nsView.cachedFallbackAlpha == nil || abs((nsView.cachedFallbackAlpha ?? 0) - fallbackBackdropAlpha) > 0.005 {
            nsView.cachedFallbackAlpha = fallbackBackdropAlpha
            nsView.fallbackView.alphaValue = fallbackBackdropAlpha
        }
    }
}

// MARK: - Static GPU-Composited Shadow Path View

public final class NotchStaticShadowNSView: NSView {
    public var cornerRadius: CGFloat = 13
    public var concaveRadius: CGFloat = 14
    public var dockMode: NotchDockMode = .topDocked

    fileprivate var lastBounds: CGRect = .zero
    fileprivate var lastCornerRadius: CGFloat = -1
    fileprivate var lastConcaveRadius: CGFloat = -1
    fileprivate var lastDockMode: NotchDockMode?
    fileprivate var lastShadowOpacity: Float = -1
    fileprivate var lastShadowRadius: CGFloat = -1
    fileprivate var lastShadowOffset: CGSize = CGSize(width: -999, height: -999)
    fileprivate var lastShadowColorCG: CGColor?

    public override var isFlipped: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func layout() {
        super.layout()
        updateShadowPath()
    }

    public func updateShadowPath() {
        guard let layer else { return }
        if lastShadowOpacity <= 0.001 {
            if layer.shadowPath != nil {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.shadowPath = nil
                CATransaction.commit()
            }
            return
        }
        guard bounds.width > 1, bounds.height > 1 else { return }
        let needsPath = abs(bounds.width - lastBounds.width) > 0.25
            || abs(bounds.height - lastBounds.height) > 0.25
            || abs(cornerRadius - lastCornerRadius) > 0.25
            || abs(concaveRadius - lastConcaveRadius) > 0.25
            || dockMode != lastDockMode
        guard needsPath else { return }

        lastBounds = bounds
        lastCornerRadius = cornerRadius
        lastConcaveRadius = concaveRadius
        lastDockMode = dockMode

        let path = NotchCapsuleShape(
            bottomCornerRadius: cornerRadius,
            concaveRadius: concaveRadius,
            dockMode: dockMode
        ).path(in: bounds)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.shadowPath = path.cgPath
        CATransaction.commit()
    }
}

public struct NotchStaticShadowView: NSViewRepresentable {
    public let cornerRadius: CGFloat
    public let concaveRadius: CGFloat
    public let dockMode: NotchDockMode
    public let shadowColor: NSColor
    public let shadowOpacity: Float
    public let shadowRadius: CGFloat
    public let shadowOffset: CGSize

    public init(
        cornerRadius: CGFloat,
        concaveRadius: CGFloat,
        dockMode: NotchDockMode,
        shadowColor: NSColor,
        shadowOpacity: Float,
        shadowRadius: CGFloat,
        shadowOffset: CGSize
    ) {
        self.cornerRadius = cornerRadius
        self.concaveRadius = concaveRadius
        self.dockMode = dockMode
        self.shadowColor = shadowColor
        self.shadowOpacity = shadowOpacity
        self.shadowRadius = shadowRadius
        self.shadowOffset = shadowOffset
    }

    public func makeNSView(context: Context) -> NotchStaticShadowNSView {
        let view = NotchStaticShadowNSView(frame: .zero)
        view.wantsLayer = true
        view.layer?.masksToBounds = false
        view.layer?.backgroundColor = NSColor.clear.cgColor
        updateNSView(view, context: context)
        return view
    }

    public func updateNSView(_ nsView: NotchStaticShadowNSView, context: Context) {
        nsView.cornerRadius = cornerRadius
        nsView.concaveRadius = concaveRadius
        nsView.dockMode = dockMode
        if let layer = nsView.layer {
            let colorCG = shadowColor.cgColor
            let opacityChanged = abs(nsView.lastShadowOpacity - shadowOpacity) > 0.001
            let radiusChanged = abs(nsView.lastShadowRadius - shadowRadius) > 0.1
            let offsetChanged = abs(nsView.lastShadowOffset.width - shadowOffset.width) > 0.1
                || abs(nsView.lastShadowOffset.height - shadowOffset.height) > 0.1
            let colorChanged = nsView.lastShadowColorCG !== colorCG

            if opacityChanged || radiusChanged || offsetChanged || colorChanged {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if colorChanged {
                    layer.shadowColor = colorCG
                    nsView.lastShadowColorCG = colorCG
                }
                if opacityChanged {
                    layer.shadowOpacity = shadowOpacity
                    nsView.lastShadowOpacity = shadowOpacity
                }
                if radiusChanged {
                    layer.shadowRadius = shadowRadius
                    nsView.lastShadowRadius = shadowRadius
                }
                if offsetChanged {
                    layer.shadowOffset = shadowOffset
                    nsView.lastShadowOffset = shadowOffset
                }
                CATransaction.commit()
            }
        }
        nsView.updateShadowPath()
    }
}
