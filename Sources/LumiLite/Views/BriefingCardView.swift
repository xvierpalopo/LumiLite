import LumiLiteCore
import SwiftUI

/// 1:1 Return / Morning Briefing Card matching Lumi.app v1.0.5 (`.whatsnew.catchup` / `ZZ`).
public struct BriefingCardView: View {
    let state: BriefingCardState
    let look: LumiLook
    let isCalm: Bool
    let clock24: Bool
    let language: AppLanguage
    let palette: ThemePalette
    let contentTop: CGFloat
    let onSelectPage: (LumiPage) -> Void
    let onOpenToday: () -> Void
    let onDismiss: () -> Void

    public init(
        state: BriefingCardState,
        look: LumiLook,
        isCalm: Bool,
        clock24: Bool,
        language: AppLanguage,
        palette: ThemePalette,
        contentTop: CGFloat,
        onSelectPage: @escaping (LumiPage) -> Void,
        onOpenToday: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.state = state
        self.look = look
        self.isCalm = isCalm
        self.clock24 = clock24
        self.language = language
        self.palette = palette
        self.contentTop = contentTop
        self.onSelectPage = onSelectPage
        self.onOpenToday = onOpenToday
        self.onDismiss = onDismiss
    }

    public var body: some View {
        let isID = language == .id
        let topPad = contentTop > 0
            ? BriefingCardVerticalLayout.topPaddingWithNotch
            : BriefingCardVerticalLayout.topPaddingWithoutNotch

        VStack(alignment: .leading, spacing: BriefingCardVerticalLayout.sectionSpacing) {
            // Zone 1: Pinned Header (.cu-head.has-lumi)
            headerView
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)

            // Zone 2: Bounded Scrollable Agenda List (.cu-agenda)
            if !state.items.isEmpty {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: BriefingCardVerticalLayout.rowSpacing) {
                        ForEach(state.items) { item in
                            agendaRow(item)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.trailing, 2)
                }
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .layoutPriority(0)
            } else {
                Spacer(minLength: 0)
            }

            // Zone 3: Pinned Footer (.cu-foot): Open Today + Got it
            footerView(isID: isID)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        }
        .padding(.top, contentTop + topPad)
        .padding(.horizontal, 20)
        .padding(.bottom, BriefingCardVerticalLayout.bottomSafePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var headerView: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.greetingHeadline(language: language))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                summaryLine
            }

            Spacer(minLength: 4)

            // Top-right Lumi mascot + crisp pixel time-of-day badge
            ZStack(alignment: .topTrailing) {
                LumiPixelMascotView(
                    look: look,
                    height: 52,
                    body: true,
                    centerBody: true,
                    mood: state.kind == .hello ? .hello : .delight,
                    isCalm: isCalm
                )

                pixelTimeBadge(isDaytime: state.isDaytime)
                    .offset(x: 4, y: -3)
            }
            .frame(width: 70, height: 54)
        }
    }

    private func agendaRow(_ item: BriefingAgendaItem) -> some View {
        Button {
            onSelectPage(item.targetPage)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(item.timeLabel)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(item.isUrgent ? palette.dangerColor : palette.text2)
                    .frame(width: 56, alignment: .leading)
                    .lineLimit(1)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.raised)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(palette.rim, lineWidth: 0.6)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func footerView(isID: Bool) -> some View {
        HStack(spacing: 14) {
            if state.items.count > BriefingCardVerticalLayout.maxUnscrolledRows {
                Text(isID ? "\(state.items.count) agenda" : "\(state.items.count) items")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.text3)
                    .monospacedDigit()
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                onOpenToday()
            } label: {
                Text(isID ? "Buka Hari ini" : "Open Today")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.text2)
            }
            .buttonStyle(.plain)

            Button {
                onDismiss()
            } label: {
                Text(isID ? "Oke" : "Got it")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(palette.accent))
            }
            .buttonStyle(.plain)
        }
    }

    private var summaryLine: some View {
        let prefix = state.lastHerePrefix(clock24: clock24, language: language)
        if let count = state.needsCountLabel(language: language) {
            return AnyView(
                HStack(spacing: 4) {
                    Text(prefix)
                        .foregroundStyle(palette.text3)
                    Text("·")
                        .foregroundStyle(palette.text3)
                    Text(count)
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.foreground)
                }
                .font(.system(size: 12))
                .monospacedDigit()
                .lineLimit(1)
            )
        } else {
            return AnyView(
                Text(state.summarySubtitle(clock24: clock24, language: language))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text3)
                    .lineLimit(2)
            )
        }
    }

    private func pixelTimeBadge(isDaytime: Bool) -> some View {
        Canvas { ctx, size in
            let grid: [String] = isDaytime
                ? ["o.o.o", ".ooo.", "ooooo", ".ooo.", "o.o.o"]
                : [".yyy", "yy..", "y...", "yy..", ".yyy"]
            let pixel: CGFloat = 2.5
            let color: Color = isDaytime ? palette.warnColor : Color(hex: "#ffd166")
            for (r, row) in grid.enumerated() {
                for (c, ch) in row.enumerated() where ch != "." {
                    let rect = CGRect(x: CGFloat(c) * pixel, y: CGFloat(r) * pixel, width: pixel, height: pixel)
                    ctx.fill(Path(rect), with: .color(color))
                }
            }
        }
        .frame(width: 14, height: 14)
        .allowsHitTesting(false)
    }
}
