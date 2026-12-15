import LumiLiteCore
import SwiftUI

public struct CampusOnboardingView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var isSelectingUIFaculty: Bool = false
    @State private var selectedUIFaculty: UIFacultyMode = .fasilkom

    public init(viewModel: NotchViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    public var body: some View {
        let isID = viewModel.settings.language == .id

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                if viewModel.settings.lumi {
                    LumiPixelMascotView(
                        look: viewModel.settings.lumiLook,
                        height: 34,
                        body: true,
                        mood: .idle,
                        isCalm: viewModel.settings.lumiCalm
                    )
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(isID ? "Pilih Kampusmu" : "Choose Your Campus")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text(isID
                         ? "Lumi akan menyesuaikan tab LMS & jadwal kuliahmu."
                         : "Lumi will tailor your LMS and class schedule tabs.")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(CampusProfile.allCases) { campus in
                            campusCard(campus, isID: isID)
                        }
                    }

                    if isSelectingUIFaculty {
                        uiFacultySelector(isID: isID)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }

            HStack {
                Text(isID ? "Bisa diganti kapan saja di Pengaturan" : "You can switch anytime in Settings")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
                Spacer()
                Button(isID ? "Atur nanti" : "Skip for now") {
                    withAnimation(TabTransitions.animation(for: viewModel.settings.tabAnim)) {
                        viewModel.skipCampusOnboarding()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.text2)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(palette.raised))
            }
        }
        .padding(.top, 2)
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func campusCard(_ campus: CampusProfile, isID: Bool) -> some View {
        let badgeTint = Color(hex: campus.accentHintHex, fallback: palette.accent)
        let isHighlighted = (campus == .ui && isSelectingUIFaculty)

        return Button {
            if campus == .ui {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isSelectingUIFaculty = true
                }
                viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
            } else {
                withAnimation(TabTransitions.animation(for: viewModel.settings.tabAnim)) {
                    viewModel.selectCampus(campus, navigateToCampusTab: true)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    CampusLogoView(campusID: campus.logoID, size: 25)

                    Text(campus.shortName)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(badgeTint))

                    if campus.isBeta {
                        Text("Beta")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(palette.warnColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(palette.warnColor.opacity(0.18)))
                    }

                    Spacer(minLength: 0)

                    Image(systemName: isHighlighted ? "chevron.down.circle.fill" : "arrow.right.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(isHighlighted ? badgeTint : palette.text3)
                }

                Text(campus.displayName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 3) {
                    tagChip(campus == .ui ? "SCELE / EMAS 3" : campus.lmsName)
                    tagChip(campus.scheduleName)
                }

                Spacer(minLength: 0)

                Text(campus.lmsAuthMethod)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(palette.raised)
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(isHighlighted ? badgeTint.opacity(0.85) : palette.rim, lineWidth: isHighlighted ? 1.3 : 0.75)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(campus.loginMethodDescription(language: isID ? .id : .en))
    }

    private func uiFacultySelector(isID: Bool) -> some View {
        let uiTint = Color(hex: CampusProfile.ui.accentHintHex, fallback: palette.accent)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                CampusLogoView(campusID: "ui", size: 16)
                Text(isID ? "Pilih Fakultas UI" : "Choose UI Faculty")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(palette.foreground)
                Spacer(minLength: 4)
                Button {
                    withAnimation(TabTransitions.animation(for: viewModel.settings.tabAnim)) {
                        viewModel.selectCampus(.ui, uiFacultyMode: selectedUIFaculty, navigateToCampusTab: true)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(isID ? "Lanjut" : "Continue")
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(palette.accent))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 7) {
                facultyOptionCard(
                    mode: .fasilkom,
                    title: "Fasilkom UI",
                    badge: "Default",
                    detail: isID ? "SCELE + SLCM (+ EMAS 3 opsional)" : "SCELE + SLCM (+ optional EMAS 3)",
                    tint: uiTint
                )

                facultyOptionCard(
                    mode: .nonFasilkom,
                    title: isID ? "Fakultas Lain di UI" : "Other UI Faculties",
                    badge: nil,
                    detail: isID ? "EMAS 3 + jadwal UI" : "EMAS 3 + UI schedule",
                    tint: uiTint
                )
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.raised)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(uiTint.opacity(0.45), lineWidth: 0.9)
                )
        )
    }

    private func facultyOptionCard(
        mode: UIFacultyMode,
        title: String,
        badge: String?,
        detail: String,
        tint: Color
    ) -> some View {
        let isSelected = selectedUIFaculty == mode

        return Button {
            selectedUIFaculty = mode
            viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? palette.accent : palette.text3)

                    Text(title)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)

                    if let badge {
                        Text(badge)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(tint))
                    }
                }

                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }
            .padding(7.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.pressed)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(isSelected ? palette.accent.opacity(0.75) : palette.rim, lineWidth: isSelected ? 1.1 : 0.6)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func tagChip(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(palette.foreground)
            .lineLimit(1)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(palette.pressed))
    }
}
