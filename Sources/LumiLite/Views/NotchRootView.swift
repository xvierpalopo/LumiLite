import LumiLiteCore
import SwiftUI

public struct NotchRootView: View {
    @Bindable var viewModel: NotchViewModel
    @Environment(\.colorScheme) private var systemColorScheme

    @State private var isExpandSettled: Bool = false
    @State private var expandSettleWorkItem: DispatchWorkItem?

    public init(viewModel: NotchViewModel) {
        self.viewModel = viewModel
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
        let capsuleW = max(1, layout.capsuleWidth)
        let capsuleH = max(1, layout.bodyHeight)
        let bodyW = max(1, layout.bodyWidth)

        ZStack(alignment: frameAlignment) {
            ZStack(alignment: .top) {
                // ExpandedNotchView is locked to its target expanded dimensions inside the clipping
                // NotchCapsuleShape so spring expand/collapse never reflows tab interiors per frame.
                if viewModel.isExpanded {
                    ExpandedNotchView(
                        viewModel: viewModel,
                        palette: palette,
                        contentTop: expandedLayout.contentTop,
                        isExpandSettled: isExpandSettled
                    )
                    .frame(width: expandedLayout.bodyWidth, height: expandedLayout.bodyHeight, alignment: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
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
                    .frame(width: bodyW, height: capsuleH, alignment: .top)
                    .padding(.horizontal, layout.earHorizontalOverhang)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                } else {
                    CollapsedNotchView(viewModel: viewModel, palette: palette, layout: layout)
                        .frame(width: bodyW, height: capsuleH, alignment: .top)
                        .padding(.horizontal, layout.earHorizontalOverhang)
                }
            }
            .frame(width: capsuleW, height: capsuleH, alignment: .top)
            .background(
                NotchSurfaceBackground(
                    settings: viewModel.settings,
                    palette: palette,
                    isExpanded: viewModel.isExpanded
                )
            )
            .clipShape(shape)
            .overlay(
                shape
                    .stroke(palette.rim, lineWidth: viewModel.isExpanded ? 1.0 : 0.75)
                    .allowsHitTesting(false)
            )
            .shadow(
                color: viewModel.isExpanded
                    ? Color.black.opacity(palette.isLight ? 0.20 : 0.48)
                    : (layout.dockMode == .floating
                        ? Color.black.opacity(palette.isLight ? 0.16 : 0.36)
                        : (palette.isLight ? Color.black.opacity(0.12) : .clear)),
                radius: viewModel.isExpanded ? 14 : (layout.dockMode == .floating ? 10 : 6),
                y: viewModel.isExpanded ? 6 : (layout.dockMode == .floating ? 4 : 2)
            )
            .scaleEffect(layout.scale, anchor: scaleAnchor)
            .opacity(isTucked ? 0.01 : 1.0)
            .animation(viewModel.isDraggingPanel ? nil : viewModel.springAnimation, value: layout)
            .animation(.easeInOut(duration: 0.2), value: isTucked)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: frameAlignment)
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
