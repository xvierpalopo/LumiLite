import LumiLiteCore
import SwiftUI

public struct NotchRootView: View {
    @Bindable var viewModel: NotchViewModel
    @Environment(\.colorScheme) private var systemColorScheme

    @State private var isExpandSettled: Bool = false
    @State private var expandSettleWorkItem: DispatchWorkItem?

    private let onDragBegan: ((CGPoint) -> Void)?
    private let onDragChanged: ((CGPoint) -> Void)?
    private let onDragEnded: ((CGPoint) -> Void)?

    public init(
        viewModel: NotchViewModel,
        onDragBegan: ((CGPoint) -> Void)? = nil,
        onDragChanged: ((CGPoint) -> Void)? = nil,
        onDragEnded: ((CGPoint) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.onDragBegan = onDragBegan
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
    }

    public var body: some View {
        let layout = viewModel.currentLayout
        let expandedLayout = viewModel.expandedTargetLayout
        let palette = ThemePalette.resolve(
            settings: viewModel.settings,
            accent: viewModel.effectiveAccentColor,
            systemColorScheme: systemColorScheme
        )
        let shape = NotchCapsuleShape(
            bottomCornerRadius: layout.cornerRadius,
            concaveRadius: layout.concaveRadius,
            dockMode: layout.dockMode
        )

        let isTucked = viewModel.settings.smartMode
            && !viewModel.isExpanded
            && !viewModel.isPeeking
            && viewModel.activeAlert == nil
            && !viewModel.isHoveringNotch
            && !viewModel.isDraggingPanel

        let (frameAlignment, scaleAnchor) = canvasAlignment(for: layout.dockMode, verticalAnchor: viewModel.canvasVerticalAnchor)
        let expandDir = NotchGeometryEngine.expandDirection(for: layout.dockMode)
        let expandTransitionAnchor: UnitPoint = {
            switch expandDir {
            case .down: return .top
            case .up: return .bottom
            case .right: return .leading
            case .left: return .trailing
            }
        }()
        let capsuleW = max(1, layout.capsuleWidth)
        let capsuleH = max(1, layout.bodyHeight)
        let bodyW = max(1, layout.bodyWidth)
        let isGlassTheme = (viewModel.settings.theme == .glass)

        ZStack(alignment: frameAlignment) {
            ZStack(alignment: frameAlignment) {
                // ExpandedNotchView is locked to its target expanded dimensions inside the clipping
                // NotchCapsuleShape so spring expand/collapse never reflows tab interiors per frame.
                if viewModel.isExpanded {
                    ExpandedNotchView(
                        viewModel: viewModel,
                        palette: palette,
                        contentTop: expandedLayout.contentTop,
                        isExpandSettled: isExpandSettled,
                        onDragBegan: onDragBegan,
                        onDragChanged: onDragChanged,
                        onDragEnded: onDragEnded
                    )
                    .frame(width: expandedLayout.bodyWidth, height: expandedLayout.bodyHeight, alignment: frameAlignment)
                    .zIndex(1)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.98, anchor: expandTransitionAnchor)),
                            removal: .opacity.animation(.easeOut(duration: 0.10))
                        )
                    )
                } else if let briefing = viewModel.activeBriefing {
                    BriefingCardView(
                        state: briefing,
                        look: viewModel.settings.lumiLook,
                        isCalm: viewModel.settings.lumiCalm,
                        clock24: viewModel.settings.clock24,
                        language: viewModel.settings.language,
                        palette: palette,
                        contentTop: layout.contentTop,
                        onSelectPage: { page in
                            viewModel.openPageFromBriefing(page)
                        },
                        onOpenToday: {
                            viewModel.openTodayFromBriefing()
                        },
                        onDismiss: {
                            viewModel.dismissBriefing()
                        }
                    )
                    .frame(width: bodyW, height: capsuleH, alignment: frameAlignment)
                    .padding(.horizontal, layout.earHorizontalOverhang)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
                } else {
                    CollapsedNotchView(viewModel: viewModel, palette: palette, layout: layout)
                        .frame(width: bodyW, height: capsuleH, alignment: frameAlignment)
                        .padding(.horizontal, layout.earHorizontalOverhang)
                        // Removal is immediate: the live strip ("Title · Artist" / lyric) sits on the same
                        // row as the expanded header and must never fade underneath it during the spring.
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .frame(width: capsuleW, height: capsuleH, alignment: frameAlignment)
            .background {
                NotchSurfaceBackground(
                    settings: viewModel.settings,
                    palette: palette,
                    isExpanded: viewModel.isExpanded,
                    cornerRadius: layout.cornerRadius,
                    dockMode: layout.dockMode
                )
                .allowsHitTesting(false)
            }
            .clipShape(shape)
            .overlay {
                if isGlassTheme {
                    LiquidGlassRimOverlay(
                        shape: shape,
                        isLight: palette.isLight,
                        shine: viewModel.settings.glassShine,
                        isExpanded: viewModel.isExpanded,
                        transparency: viewModel.settings.liquidGlassTransparency
                    )
                } else {
                    shape
                        .stroke(palette.rim, lineWidth: viewModel.isExpanded ? 1.0 : 0.75)
                        .allowsHitTesting(false)
                }
            }
            .background {
                if !isGlassTheme {
                    NotchStaticShadowView(
                        cornerRadius: layout.cornerRadius,
                        concaveRadius: layout.concaveRadius,
                        dockMode: layout.dockMode,
                        shadowColor: .black,
                        shadowOpacity: viewModel.isExpanded
                            ? (palette.isLight ? 0.22 : 0.48)
                            : (palette.isLight ? 0.12 : 0.0),
                        shadowRadius: viewModel.isExpanded ? 14 : 6,
                        shadowOffset: CGSize(width: 0, height: viewModel.isExpanded ? -6 : -2)
                    )
                    .allowsHitTesting(false)
                }
            }
            .scaleEffect(layout.scale, anchor: scaleAnchor)
            .opacity(isTucked ? 0.01 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: isTucked)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: frameAlignment)
        .animation(viewModel.isDraggingPanel ? nil : viewModel.springAnimation, value: layout)
        .environment(\.colorScheme, palette.isLight ? .light : .dark)
        .ignoresSafeArea()
        .onChange(of: layout) { _, _ in
            viewModel.onCapsuleGeometryChanged?()
        }
        .onChange(of: viewModel.isExpanded) { _, expanded in
            scheduleExpandSettle(expanded: expanded)
        }
        .onAppear {
            if viewModel.isExpanded {
                isExpandSettled = true
            }
        }
        .onDisappear {
            expandSettleWorkItem?.cancel()
            expandSettleWorkItem = nil
        }
    }

    private func scheduleExpandSettle(expanded: Bool) {
        expandSettleWorkItem?.cancel()
        expandSettleWorkItem = nil
        guard expanded else {
            isExpandSettled = false
            return
        }
        isExpandSettled = false
        let work = DispatchWorkItem {
            if viewModel.isExpanded {
                isExpandSettled = true
            }
        }
        expandSettleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: work)
    }

    private func canvasAlignment(
        for dockMode: NotchDockMode,
        verticalAnchor: NotchCanvasVerticalAnchor
    ) -> (Alignment, UnitPoint) {
        if case .sideDocked(let side) = dockMode {
            return side < 0 ? (.leading, .leading) : (.trailing, .trailing)
        }
        switch verticalAnchor {
        case .top:
            return (.top, .top)
        case .bottom:
            return (.bottom, .bottom)
        case .center:
            return (.center, .center)
        }
    }
}
