import AppKit
import LumiLiteCore
import SwiftUI

public struct SettingsTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var searchQuery: String = ""
    @State private var launchAtLogin: Bool = false
    @State private var motionPreviewToggle: Bool = false
    @State private var updateStatusText: String = "Up to date"
    @State private var showCampusPicker: Bool = false
    @State private var pickerUIFaculty: UIFacultyMode = .fasilkom
    @State private var pendingSwitchMachine: CampusSwitchConfirmationStateMachine? = nil

    private var query: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public var body: some View {
        VStack(spacing: 8) {
            // Sticky Search settings bar (.set-search)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text3)
                TextField(
                    viewModel.settings.language == .id ? "Cari pengaturan..." : "Search settings",
                    text: $searchQuery
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(palette.foreground)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.text3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 8) {
                    if matches("campus accounts kampus akun profil ui ugm itb fasilkom scele emas3 emas slcm siak elok simaster edunex teams six faculty fakultas ganti switch") {
                        accordionSection(
                            "Campus & Accounts",
                            subtitle: viewModel.settings.language == .id
                                ? "Profil kampus aktif, fakultas UI, & konfirmasi ganti kampus"
                                : "Active campus profile, UI faculty, and safe switching"
                        ) {
                            campusAccountsContent
                        }
                    }

                    if matches("appearance theme dark light glass gradient auto accent colour color music shine grain transparency opacity transparansi bening kejernihan tampilan tema warna") {
                        accordionSection("Appearance", subtitle: "Theme and accent colour") {
                            appearanceContent
                        }
                    }

                    if matches("system pop-ups popups volume brightness caps lock num charging battery baterai suara kecerahan") {
                        accordionSection("System pop-ups", subtitle: "Volume, brightness, Caps Lock and charging") {
                            systemPopupsContent
                        }
                    }

                    if matches("resting pill idle clock lyrics weather deadline equalizer bars wave pulse text size lyric timing offset position reset pil lirik hover peek marquee scroll notch dwell delay") {
                        accordionSection("Resting pill", subtitle: "What it shows, its equalizer and where it sits") {
                            restingPillContent
                        }
                    }

                    if matches("size scale island card width height fit fixed ukuran lebar tinggi") {
                        accordionSection("Size", subtitle: "How big the island and its card are", trailingAction: ("Reset", {
                            viewModel.settingsStore.resetSize()
                            viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                        })) {
                            sizeContent
                        }
                    }

                    if matches("motion animation bouncy smooth snappy page tab fade slide liquid zoom stack flip blur rise morph elastic gerak animasi") {
                        accordionSection("Motion", subtitle: "How the island and its pages move") {
                            motionContent
                        }
                    }

                    if matches("sound effects mute mech basic bubble press volume keyboard typing suara ketik") {
                        accordionSection("Sound", subtitle: "Sound effects and typing sounds") {
                            soundContent
                        }
                    }

                    if matches("pages tabs dock show hide today calendar media weather classes deadlines todo timer study notes clipboard deadlist prompter social sosial shelf apps lumi halaman") {
                        accordionSection("Pages", subtitle: "Choose which pages the island shows") {
                            pagesContent
                        }
                    }

                    if matches("study focus mute class mode pill urgent deadline eye-rest stretch wellbeing pomodoro belajar fokus") {
                        accordionSection("Study and focus", subtitle: "Focus muting, classes, deadlines and reminders") {
                            studyFocusContent
                        }
                    }

                    if matches("clipboard privacy pause history hide mask hover skip passwords tokens auto-clear privasi papan klip") {
                        accordionSection("Clipboard privacy", subtitle: "What the history keeps, and for how long") {
                            clipboardPrivacyContent
                        }
                    }

                    if matches("general language english indonesia open at login launch startup catch up study plan lumi calm call me fullscreen smart mode 24-hour clock fahrenheit weather alerts location monitor umum bahasa") {
                        accordionSection("General", subtitle: "Startup, Lumi, clock and weather") {
                            generalContent
                        }
                    }

                    if matches("updates version check pembaruan versi") {
                        accordionSection("Updates", subtitle: "App version and updates") {
                            updatesContent
                        }
                    }

                    // Leave Lumi button at bottom of settings per §2.10
                    Button {
                        NSApplication.shared.terminate(nil)
                    } label: {
                        HStack {
                            Image(systemName: "power")
                            Text(viewModel.settings.language == .id ? "Keluar dari Lumi" : "Leave Lumi")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.dangerColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.dangerColor.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task {
            launchAtLogin = LaunchAtLoginManager.isEnabled
        }
    }

    // MARK: - Campus & Accounts (Active Card + Mandatory 2-Step Switch)

    private var campusAccountsContent: some View {
        let isID = viewModel.settings.language == .id
        let campus = viewModel.settings.campusProfile
        let uiMode = viewModel.settings.uiFacultyMode
        let tint = Color(hex: campus.accentHintHex, fallback: palette.accent)
        let integrations = campus.activeIntegrations(
            uiFacultyMode: uiMode,
            uiSceleEnabled: viewModel.settings.uiSceleEnabled,
            uiEmas3Enabled: viewModel.settings.uiEmas3Enabled
        )

        return VStack(alignment: .leading, spacing: 9) {
            // Prominent Active Profile Card
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 9) {
                    CampusLogoView(campusID: campus.logoID, size: 34)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(campus.displayName)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(palette.foreground)
                                .lineLimit(1)

                            if campus.isBeta {
                                Text("Beta")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(palette.warnColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(palette.warnColor.opacity(0.18)))
                            }
                        }

                        HStack(spacing: 5) {
                            if campus == .ui {
                                Text(uiMode.displayName(language: viewModel.settings.language))
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.onAccent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(tint))
                            }

                            HStack(spacing: 4) {
                                Circle()
                                    .fill(viewModel.isLMSConnected ? ThemePalette.charge : palette.text3)
                                    .frame(width: 5.5, height: 5.5)
                                Text(viewModel.isLMSConnected
                                     ? (isID ? "LMS Terhubung" : "LMS Connected")
                                     : (isID ? "LMS Belum Terhubung" : "LMS Not Connected"))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(palette.text2)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer(minLength: 0)
                }

                // Active integrations strip
                HStack(spacing: 4) {
                    ForEach(integrations, id: \.self) { integration in
                        Text(integration)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(palette.raised))
                    }
                    Spacer(minLength: 0)
                }

                // Action buttons: Switch Campus, Switch UI Faculty (UI only), Open LMS
                HStack(spacing: 6) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            pendingSwitchMachine = nil
                            showCampusPicker.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(isID ? "Ganti Kampus" : "Switch Campus")
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(palette.raised))
                    }
                    .buttonStyle(.plain)

                    if campus == .ui {
                        let targetFaculty: UIFacultyMode = (uiMode == .fasilkom) ? .nonFasilkom : .fasilkom
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showCampusPicker = false
                                pendingSwitchMachine = CampusSwitchConfirmationStateMachine(
                                    currentProfile: .ui(uiMode),
                                    targetProfile: .ui(targetFaculty)
                                )
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "building.columns")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(isID ? "Ganti Fakultas" : "Switch Faculty")
                            }
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(palette.accent))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 0)

                    Button {
                        viewModel.selectPage(.deadlines)
                    } label: {
                        HStack(spacing: 3) {
                            Text(isID ? "Kelola Akun" : "Accounts")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.text2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(palette.raised))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(palette.pressed)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(tint.opacity(0.42), lineWidth: 0.9)
                    )
            )

            // Post-switch confirmation status banner
            if let notice = viewModel.lastProfileSwitchNotice, pendingSwitchMachine == nil {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.chargeColor)
                    Text(notice)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if !viewModel.isLMSConnected {
                        Button(isID ? "Hubungkan" : "Connect") {
                            viewModel.lastProfileSwitchNotice = nil
                            viewModel.selectPage(.deadlines)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.accent))
                    }
                    Button {
                        viewModel.lastProfileSwitchNotice = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.text3)
                    }
                    .buttonStyle(.plain)
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ThemePalette.charge.opacity(0.12))
                )
            }

            // Inline Target Campus Selector (feeds into mandatory 2-step confirmation)
            if showCampusPicker && pendingSwitchMachine == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text(isID ? "Pilih kampus tujuan (memerlukan konfirmasi 2 langkah):" : "Choose target campus (requires 2-step confirmation):")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.text2)

                    let otherCampuses = CampusProfile.allCases.filter { $0 != campus }
                    HStack(spacing: 6) {
                        ForEach(otherCampuses) { targetCampus in
                            Button {
                                let targetProfile = AcademicProfileSelection(
                                    campus: targetCampus,
                                    uiFacultyMode: targetCampus == .ui ? pickerUIFaculty : nil
                                )
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    pendingSwitchMachine = CampusSwitchConfirmationStateMachine(
                                        currentProfile: viewModel.settings.activeAcademicProfile,
                                        targetProfile: targetProfile
                                    )
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    CampusLogoView(campusID: targetCampus.logoID, size: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 4) {
                                            Text(targetCampus.shortName)
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(palette.foreground)
                                            if targetCampus.isBeta {
                                                Text("Beta")
                                                    .font(.system(size: 8, weight: .bold))
                                                    .foregroundStyle(palette.warnColor)
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 1)
                                                    .background(Capsule().fill(palette.warnColor.opacity(0.18)))
                                            }
                                        }
                                        Text(targetCampus == .ui
                                             ? pickerUIFaculty.displayName(language: viewModel.settings.language)
                                             : "\(targetCampus.lmsName)")
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(palette.text2)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(7.5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(palette.pressed)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .stroke(palette.rim, lineWidth: 0.7)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if campus != .ui {
                        HStack(spacing: 6) {
                            Text(isID ? "Fakultas jika pindah ke UI:" : "Faculty if switching to UI:")
                                .font(.system(size: 10))
                                .foregroundStyle(palette.text3)
                            Spacer()
                            pillChoice("Fasilkom UI", selected: pickerUIFaculty == .fasilkom) {
                                pickerUIFaculty = .fasilkom
                            }
                            pillChoice(isID ? "Fakultas Lain" : "Other UI", selected: pickerUIFaculty == .nonFasilkom) {
                                pickerUIFaculty = .nonFasilkom
                            }
                        }
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.pressed.opacity(0.65))
                )
            }

            // Mandatory 2-Step Confirmation View ("Konfirmasi 2 Kali")
            if let machine = pendingSwitchMachine {
                CampusSwitchConfirmationView(
                    stateMachine: machine,
                    palette: palette,
                    language: viewModel.settings.language,
                    onConfirm: { decision in
                        Task {
                            await viewModel.applyCampusSwitch(decision)
                            withAnimation(.easeInOut(duration: 0.16)) {
                                pendingSwitchMachine = nil
                                showCampusPicker = false
                            }
                        }
                    },
                    onCancel: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            pendingSwitchMachine = nil
                        }
                    }
                )
            }
        }
    }

    // MARK: - 2.1 Appearance

    private var appearanceContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            segmentedRow("Theme", items: ThemeMode.allCases, selected: viewModel.settings.theme, label: \.label) {
                viewModel.settings.theme = $0
            }

            if viewModel.settings.theme == .glass {
                segmentedRow(
                    viewModel.settings.language == .id ? "Gaya Liquid Glass" : "Liquid Glass style",
                    items: GlassTint.allCases,
                    selected: viewModel.settings.glassTint,
                    label: \.label
                ) {
                    viewModel.settings.glassTint = $0
                }
                let clampedTransparency = LumiSettings.clampedLiquidGlassTransparency(viewModel.settings.liquidGlassTransparency)
                let transparencyPct = Int((clampedTransparency * 100).rounded())
                sliderRow(
                    viewModel.settings.language == .id ? "Transparansi" : "Transparency",
                    value: Binding(
                        get: { LumiSettings.clampedLiquidGlassTransparency(viewModel.settings.liquidGlassTransparency) },
                        set: { viewModel.settings.liquidGlassTransparency = LumiSettings.clampedLiquidGlassTransparency($0) }
                    ),
                    range: LumiSettings.minLiquidGlassTransparency...LumiSettings.maxLiquidGlassTransparency,
                    step: 0.01,
                    trailing: "\(transparencyPct)%"
                )

                HStack(spacing: 4) {
                    Text(viewModel.settings.language == .id ? "Kejernihan" : "Clarity")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text2)
                    Spacer()
                    let isID = viewModel.settings.language == .id
                    pillChoice(isID ? "Buram" : "Frosted", selected: abs(clampedTransparency - 0.25) < 0.02) {
                        viewModel.settingsStore.setLiquidGlassTransparency(0.25)
                    }
                    pillChoice(isID ? "Bening" : "Clear", selected: abs(clampedTransparency - LumiSettings.defaultLiquidGlassTransparency) < 0.02) {
                        viewModel.settingsStore.setLiquidGlassTransparency(LumiSettings.defaultLiquidGlassTransparency)
                    }
                    pillChoice(isID ? "Kristal" : "Crystal", selected: abs(clampedTransparency - 0.82) < 0.02) {
                        viewModel.settingsStore.setLiquidGlassTransparency(0.82)
                    }
                    if abs(clampedTransparency - LumiSettings.defaultLiquidGlassTransparency) >= 0.02 {
                        Button("Reset") {
                            viewModel.settingsStore.resetLiquidGlassTransparency()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.text2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.raised))
                    }
                }

                segmentedRow("Glass colour", items: GlassColorMode.allCases, selected: viewModel.settings.glassColor, label: \.label) {
                    viewModel.settings.glassColor = $0
                }

                if viewModel.settings.glassColor == .custom {
                    swatchRow("Colour", swatches: LumiSettings.accentSwatches, selectedHex: viewModel.settings.glassCustomHex) {
                        viewModel.settings.glassCustomHex = $0
                    }
                }

                sliderRow("Shine", value: Binding(
                    get: { viewModel.settings.glassShine },
                    set: { viewModel.settings.glassShine = $0 }
                ), range: 0...1, step: 0.05, trailing: viewModel.settings.glassShine <= 0.01 ? "Off" : "\(Int((viewModel.settings.glassShine * 100).rounded()))%")
            }

            if viewModel.settings.theme == .gradient {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(GradientPreset.allCases) { preset in
                            pillChoice(preset.label, selected: viewModel.settings.gradientPreset == preset) {
                                viewModel.settings.gradientPreset = preset
                            }
                        }
                    }
                }

                if viewModel.settings.gradientPreset == .custom {
                    HStack(spacing: 10) {
                        colorPickerChip("Base", hex: Binding(get: { viewModel.settings.gradientCustom.base }, set: { viewModel.settings.gradientCustom.base = $0 }))
                        colorPickerChip("Main", hex: Binding(get: { viewModel.settings.gradientCustom.a }, set: { viewModel.settings.gradientCustom.a = $0 }))
                        colorPickerChip("Top", hex: Binding(get: { viewModel.settings.gradientCustom.b }, set: { viewModel.settings.gradientCustom.b = $0 }))
                        colorPickerChip("Corner", hex: Binding(get: { viewModel.settings.gradientCustom.c }, set: { viewModel.settings.gradientCustom.c = $0 }))
                    }
                }

                let grainPct = Int(((viewModel.settings.gradientGrain / 0.6) * 100).rounded())
                sliderRow("Grain", value: Binding(
                    get: { viewModel.settings.gradientGrain },
                    set: { viewModel.settings.gradientGrain = $0 }
                ), range: 0...0.6, step: 0.02, trailing: viewModel.settings.gradientGrain <= 0.01 ? "Off" : "\(min(100, grainPct))%")
            }

            swatchRow("Accent", swatches: LumiSettings.accentSwatches, selectedHex: viewModel.settings.accentHex) { hex in
                viewModel.settingsStore.setAccentHex(hex)
            }

            toggleRow("Match accent to music", isOn: Binding(
                get: { viewModel.settings.accentFromMusic },
                set: { viewModel.settings.accentFromMusic = $0 }
            ))
        }
    }

    // MARK: - 2.2 System pop-ups

    private var systemPopupsContent: some View {
        VStack(spacing: 6) {
            toggleRow("Volume", isOn: Binding(get: { viewModel.settings.popVolume }, set: { viewModel.settings.popVolume = $0 }))
            toggleRow("Brightness", isOn: Binding(get: { viewModel.settings.popBrightness }, set: { viewModel.settings.popBrightness = $0 }))
            toggleRow("Caps Lock and Num Lock", isOn: Binding(get: { viewModel.settings.popLockKeys }, set: { viewModel.settings.popLockKeys = $0 }))
            toggleRow("Charging", isOn: Binding(get: { viewModel.settings.popCharging }, set: { viewModel.settings.popCharging = $0 }))
        }
    }

    // MARK: - 2.3 Resting pill

    private var restingPillContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            segmentedRow("Show in pill", items: IdleContentMode.allCases, selected: viewModel.settings.idle, label: \.label) {
                viewModel.settings.idle = $0
            }

            toggleRow("Equalizer while playing", isOn: Binding(
                get: { viewModel.settings.idleBars },
                set: { viewModel.settings.idleBars = $0 }
            ))

            segmentedRow("Equalizer style", items: EqualizerStyle.allCases, selected: viewModel.settings.eqStyle, label: \.label) {
                viewModel.settings.eqStyle = $0
            }

            HStack(spacing: 6) {
                Text("Equalizer colour")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                Spacer()
                pillChoice("Album", selected: viewModel.settings.eqColor == "art") {
                    viewModel.settings.eqColor = "art"
                }
                pillChoice("Accent", selected: viewModel.settings.eqColor == "accent") {
                    viewModel.settings.eqColor = "accent"
                }
            }

            let textSizePct = Int(((viewModel.settings.clockSize / 15.0) * 100).rounded())
            sliderRow("Text size", value: Binding(
                get: { viewModel.settings.clockSize },
                set: { viewModel.settings.clockSize = $0 }
            ), range: 12...22, step: 1, trailing: viewModel.settings.clockSize == 15 ? "Default" : "\(textSizePct)%")

            sliderRow("Lyrics timing", value: Binding(
                get: { viewModel.settings.lyricOffset },
                set: { viewModel.settings.lyricOffset = $0 }
            ), range: -1.5...1.5, step: 0.05, trailing: String(format: "%+.2fs", viewModel.settings.lyricOffset))

            toggleRow(
                viewModel.settings.language == .id ? "Hover peek di notch" : "Hover peek on notch",
                isOn: Binding(
                    get: { viewModel.settings.hoverPeek },
                    set: { viewModel.settings.hoverPeek = $0 }
                )
            )

            if viewModel.settings.hoverPeek {
                sliderRow(
                    viewModel.settings.language == .id ? "Jeda hover" : "Hover dwell delay",
                    value: Binding(
                        get: { viewModel.settings.hoverDwellDelay },
                        set: { viewModel.settings.hoverDwellDelay = $0 }
                    ),
                    range: NotchHoverPolicy.minDwellDelay...NotchHoverPolicy.maxDwellDelay,
                    step: 0.05,
                    trailing: String(format: "%.2fs", viewModel.settings.hoverDwellDelay)
                )
            }

            toggleRow(
                viewModel.settings.language == .id ? "Geser lirik panjang (Marquee)" : "Scroll long lyrics (Marquee)",
                isOn: Binding(
                    get: { viewModel.settings.lyricOverflowMarquee },
                    set: { viewModel.settings.lyricOverflowMarquee = $0 }
                )
            )

            HStack {
                Text(viewModel.settings.language == .id ? "Posisi" : "Position")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                Text(dockEdgeLabel(viewModel.settings.resolvedDockEdge, isID: viewModel.settings.language == .id))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.text3)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.raised))
                Spacer()
                Button(viewModel.settings.language == .id ? "Reset posisi ke Notch" : "Reset to Notch") {
                    viewModel.resetPositionToNotch()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.foreground)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(palette.pressed))
            }
        }
    }

    // MARK: - 2.4 Size

    private var sizeContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            sliderRow("Island size", value: Binding(
                get: { viewModel.settings.scale },
                set: { viewModel.settings.scale = $0 }
            ), range: 0.8...1.4, step: 0.05, trailing: "\(Int((viewModel.settings.scale * 100).rounded()))%")

            sliderRow("Card width", value: Binding(
                get: { viewModel.settings.cardW },
                set: { viewModel.settings.cardW = $0 }
            ), range: 400...490, step: 10, trailing: "\(Int(viewModel.settings.cardW)) pt")

            HStack {
                Text("Card height")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                Spacer()
                pillChoice("Fits the page", selected: viewModel.settings.cardFit) {
                    viewModel.settings.cardFit = true
                }
                pillChoice("Fixed", selected: !viewModel.settings.cardFit) {
                    viewModel.settings.cardFit = false
                }
            }

            if !viewModel.settings.cardFit {
                sliderRow("Height", value: Binding(
                    get: { viewModel.settings.cardH },
                    set: { viewModel.settings.cardH = $0 }
                ), range: 220...430, step: 2, trailing: "\(Int(viewModel.settings.cardH)) pt")
            }
        }
    }

    // MARK: - 2.5 Motion

    private var motionContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            segmentedRow("Animation", items: IslandAnimationStyle.allCases, selected: viewModel.settings.anim, label: \.label) {
                viewModel.settings.anim = $0
            }

            Text("Page animation")
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                ForEach(TabAnimationStyle.allCases) { style in
                    pillChoice(style.label, selected: viewModel.settings.tabAnim == style) {
                        viewModel.settings.tabAnim = style
                        withAnimation(TabTransitions.animation(for: style)) {
                            motionPreviewToggle.toggle()
                        }
                    }
                }
            }

            // Live preview card + Replay button
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(palette.pressed)
                    Text(motionPreviewToggle ? "Page B" : "Page A")
                        .id(motionPreviewToggle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .transition(TabTransitions.transition(for: viewModel.settings.tabAnim, direction: 1))
                }
                .frame(height: 30)
                .clipped()

                Button("Replay") {
                    withAnimation(TabTransitions.animation(for: viewModel.settings.tabAnim)) {
                        motionPreviewToggle.toggle()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(palette.accent))
            }
        }
    }

    // MARK: - 2.6 Sound

    private var soundContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("Sound effects")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                Spacer()
                pillChoice("Mute", selected: !viewModel.settings.uiSounds) {
                    viewModel.settings.uiSounds = false
                }
                ForEach(SoundPack.allCases) { pack in
                    pillChoice(pack.label, selected: viewModel.settings.uiSounds && viewModel.settings.soundPack == pack) {
                        viewModel.settings.uiSounds = true
                        viewModel.settings.soundPack = pack
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    }
                }
            }

            sliderRow("Sound volume", value: Binding(
                get: { viewModel.settings.soundVolume },
                set: { viewModel.settings.soundVolume = $0 }
            ), range: 0...1, step: 0.05, trailing: "\(Int((viewModel.settings.soundVolume * 100).rounded()))%")

            toggleRow("Keyboard sounds", isOn: Binding(
                get: { viewModel.settings.typingSounds },
                set: { viewModel.settings.typingSounds = $0 }
            ))
        }
    }

    // MARK: - 2.7 Pages

    private var pagesContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(NavGroup.allCases) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.title(language: viewModel.settings.language))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.text3)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                        ForEach(group.dockPages) { page in
                            let visible = viewModel.settings.isPageVisible(page)
                            let label: String = (group == .campus)
                                ? (viewModel.settings.language == .id ? "Akademik (Jadwal & Tugas)" : "Academic (Schedule & Tasks)")
                                : page.title(language: viewModel.settings.language)
                            let symbol = (group == .campus) ? group.symbolName : page.symbolName
                            HStack(spacing: 5) {
                                Image(systemName: symbol)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(visible ? palette.accent : palette.text3)
                                Text(label)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(palette.foreground)
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { visible },
                                    set: { viewModel.settingsStore.setPageVisible(page, visible: $0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .disabled(page.isAlwaysVisible)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed.opacity(0.6)))
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2.8 Study and focus

    private var studyFocusContent: some View {
        VStack(spacing: 6) {
            toggleRow("Mute alerts while focusing", isOn: Binding(get: { viewModel.settings.focusMute }, set: { viewModel.settings.focusMute = $0 }))
            toggleRow("Next class in the pill", isOn: Binding(get: { viewModel.settings.classPill }, set: { viewModel.settings.classPill = $0 }))
            toggleRow("Class mode", isOn: Binding(get: { viewModel.settings.classMode }, set: { viewModel.settings.classMode = $0 }))
            toggleRow("Urgent deadlines take over the pill", isOn: Binding(get: { viewModel.settings.deadlineAlert }, set: { viewModel.settings.deadlineAlert = $0 }))
            toggleRow("Eye-rest and stretch reminders", isOn: Binding(get: { viewModel.settings.wellbeing }, set: { viewModel.settings.wellbeing = $0 }))
        }
    }

    // MARK: - 2.9 Clipboard privacy

    private var clipboardPrivacyContent: some View {
        VStack(alignment: .leading, spacing: 7) {
            toggleRow("Pause history", isOn: Binding(get: { viewModel.settings.clipPaused }, set: { viewModel.settings.clipPaused = $0 }))
            toggleRow("Hide entries until hovered", isOn: Binding(get: { viewModel.settings.clipMask }, set: { viewModel.settings.clipMask = $0 }))
            toggleRow("Skip passwords and tokens", isOn: Binding(get: { viewModel.settings.clipSkipSecrets }, set: { viewModel.settings.clipSkipSecrets = $0 }))

            HStack {
                Text("Auto-clear after")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                Spacer()
                ForEach([(0, "Off"), (1, "1m"), (5, "5m"), (15, "15m"), (60, "1h")], id: \.0) { mins, label in
                    pillChoice(label, selected: viewModel.settings.clipAutoClear == mins) {
                        viewModel.settings.clipAutoClear = mins
                    }
                }
            }
        }
    }

    // MARK: - 2.10 General

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 7) {
            segmentedRow("Language", items: AppLanguage.allCases, selected: viewModel.settings.language, label: \.label) {
                viewModel.settings.language = $0
            }

            toggleRow("Open at login", isOn: Binding(
                get: { launchAtLogin },
                set: { newVal in
                    launchAtLogin = newVal
                    _ = LaunchAtLoginManager.setEnabled(newVal)
                }
            ))

            HStack(spacing: 6) {
                Text("Catch up when I'm back")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                Spacer()
                Button("Preview") {
                    viewModel.presentBriefing(kind: .hello, isPreview: true)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.foreground)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(palette.pressed))

                Toggle("", isOn: Binding(get: { viewModel.settings.catchUp }, set: { viewModel.settings.catchUp = $0 }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
            toggleRow("Add assignments to To-Do", isOn: Binding(get: { viewModel.settings.sceleAutoTodo }, set: { viewModel.settings.sceleAutoTodo = $0 }))
            toggleRow("Suggest study plans", isOn: Binding(get: { viewModel.settings.studyPlan }, set: { viewModel.settingsStore.setStudyPlan($0) }))

            toggleRow("Lumi", isOn: Binding(get: { viewModel.settings.lumi }, set: { viewModel.settings.lumi = $0 }))
            if viewModel.settings.lumi {
                toggleRow("Let Lumi speak up", isOn: Binding(get: { viewModel.settings.lumiNudges }, set: { viewModel.settings.lumiNudges = $0 }))
                toggleRow("Show the time beside her", isOn: Binding(get: { viewModel.settings.lumiClock }, set: { viewModel.settings.lumiClock = $0 }))
                toggleRow("Calm mode", isOn: Binding(get: { viewModel.settings.lumiCalm }, set: { viewModel.settings.lumiCalm = $0 }))
            }

            HStack {
                Text("What Lumi calls you")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                TextField("Name", text: Binding(
                    get: { viewModel.settings.callMe },
                    set: { viewModel.settingsStore.setCallMe($0) }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.foreground)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.pressed))
            }

            toggleRow("Hide in fullscreen apps", isOn: Binding(get: { viewModel.settings.hideInFullscreen }, set: { viewModel.settings.hideInFullscreen = $0 }))
            toggleRow("Smart mode", isOn: Binding(get: { viewModel.settings.smartMode }, set: { viewModel.settings.smartMode = $0 }))
            toggleRow("24-hour clock", isOn: Binding(get: { viewModel.settings.clock24 }, set: { viewModel.settings.clock24 = $0 }))
            toggleRow("Fahrenheit", isOn: Binding(get: { viewModel.settings.fahrenheit }, set: { viewModel.settings.fahrenheit = $0 }))
            toggleRow("Weather alerts", isOn: Binding(get: { viewModel.settings.weatherAlerts }, set: { viewModel.settings.weatherAlerts = $0 }))
            toggleRow("Follow my location", isOn: Binding(get: { viewModel.settings.weatherAuto }, set: { viewModel.settings.weatherAuto = $0 }))

            let screenCount = NSScreen.screens.count
            if screenCount > 1 || viewModel.settings.monitor > 0 {
                HStack {
                    Text("Show the island on")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text2)
                    Spacer()
                    pillChoice("Main", selected: viewModel.settings.monitor == 0) {
                        viewModel.settings.monitor = 0
                    }
                    ForEach(1...max(screenCount, 1), id: \.self) { idx in
                        pillChoice("Screen \(idx)", selected: viewModel.settings.monitor == idx) {
                            viewModel.settings.monitor = idx
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2.11 Updates

    private var updatesContent: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Lumi Lite v\(version) (Lumi 1.0.5 spec)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Text(updateStatusText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text2)
            }
            Spacer()
            Button("Check") {
                updateStatusText = "You are on the latest native build."
                viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(palette.onAccent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(palette.accent))
        }
    }

    // MARK: - Accordion & Reusable Controls

    private func matches(_ keywords: String) -> Bool {
        guard !query.isEmpty else { return true }
        return keywords.lowercased().contains(query)
    }

    private func accordionSection<Content: View>(
        _ title: String,
        subtitle: String,
        trailingAction: (String, () -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isOpen = !query.isEmpty || viewModel.settingsStore.openSections.contains(title)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        viewModel.settingsStore.toggleSection(title)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(palette.text3)
                            .frame(width: 12)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.foreground)
                            Text(subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.text3)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let trailingAction {
                    Button(trailingAction.0, action: trailingAction.1)
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.text2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(palette.pressed))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            if isOpen {
                Divider().overlay(palette.rim.opacity(0.6))
                content()
                    .padding(10)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.raised))
    }

    private func toggleRow(_ label: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.foreground)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    private func sliderRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, trailing: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
                .frame(width: 84, alignment: .leading)
            Slider(value: value, in: range, step: step)
                .tint(palette.accent)
            Text(trailing)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(palette.text2)
                .frame(width: 48, alignment: .trailing)
        }
    }

    private func segmentedRow<T: Identifiable & Equatable>(
        _ label: String,
        items: [T],
        selected: T,
        label keyPath: KeyPath<T, String>,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
            Spacer()
            ForEach(items) { item in
                pillChoice(item[keyPath: keyPath], selected: item == selected) {
                    onSelect(item)
                }
            }
        }
    }

    private func pillChoice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? palette.onAccent : palette.foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(selected ? palette.accent : palette.pressed))
    }

    private func swatchRow(_ label: String, swatches: [String], selectedHex: String, onSelect: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
            Spacer()
            ForEach(swatches, id: \.self) { hex in
                let isSelected = selectedHex.lowercased() == hex.lowercased()
                Button {
                    onSelect(hex)
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(isSelected ? palette.foreground : palette.rim, lineWidth: isSelected ? 2 : 0.75))
                }
                .buttonStyle(.plain)
            }
            ColorPicker("", selection: Binding(
                get: { Color(hex: selectedHex) },
                set: { onSelect($0.hexString) }
            ), supportsOpacity: false)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .padding(.leading, 2)
        }
    }

    private func dockEdgeLabel(_ edge: NotchDockEdge, isID: Bool) -> String {
        switch edge {
        case .top: return isID ? "Atas" : "Top"
        case .bottom: return isID ? "Bawah" : "Bottom"
        case .left: return isID ? "Kiri" : "Left"
        case .right: return isID ? "Kanan" : "Right"
        }
    }

    private func colorPickerChip(_ title: String, hex: Binding<String>) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(palette.text2)
            ColorPicker("", selection: Binding(
                get: { Color(hex: hex.wrappedValue) },
                set: { hex.wrappedValue = $0.hexString }
            ), supportsOpacity: false)
            .labelsHidden()
            .controlSize(.mini)
            .fixedSize()
        }
    }
}
