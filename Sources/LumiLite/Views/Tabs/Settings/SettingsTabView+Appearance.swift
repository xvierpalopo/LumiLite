import LumiLiteCore
import SwiftUI

// Appearance category: Appearance · Resting pill · System pop-ups · Size · Motion.
extension SettingsTabView {
    // MARK: Appearance (Glass = Lumi Glass + Lumi Lite Liquid Glass, one control set)

    var appearanceContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            segmentedRow(label("theme"), items: ThemeMode.allCases, selected: viewModel.settings.theme, label: \.label) {
                viewModel.settings.theme = $0
            }

            if viewModel.settings.theme == .glass {
                glassControls
            }

            if viewModel.settings.theme == .gradient {
                gradientControls
            }

            swatchRow(label("accent"), swatches: LumiSettings.accentSwatches, selectedHex: viewModel.settings.accentHex) { hex in
                viewModel.settingsStore.setAccentHex(hex)
            }

            itemToggle("accentFromMusic", isOn: Binding(
                get: { viewModel.settings.accentFromMusic },
                set: { viewModel.settings.accentFromMusic = $0 }
            ))
        }
    }

    private var glassControls: some View {
        let transparency = LumiSettings.clampedLiquidGlassTransparency(viewModel.settings.liquidGlassTransparency)
        let clarity = GlassTransparency.clarity(for: transparency)
        return VStack(alignment: .leading, spacing: 8) {
            segmentedRow(label("glassStyle"), items: GlassTint.allCases, selected: viewModel.settings.glassTint, label: \.label) {
                viewModel.settings.glassTint = $0
            }

            // One Transparency slider drives the Liquid Glass material; Lumi's glassOpacity follows it.
            sliderRow(
                label("transparency"),
                value: Binding(
                    get: { LumiSettings.clampedLiquidGlassTransparency(viewModel.settings.liquidGlassTransparency) },
                    set: { viewModel.settingsStore.setLiquidGlassTransparency($0) }
                ),
                range: GlassTransparency.range,
                step: 0.01,
                trailing: GlassTransparency.percentLabel(transparency)
            )

            choiceRow(leading: { rowLabel(label("glassClarity"), extra: true) }) {
                ForEach(GlassTransparency.Clarity.allCases) { preset in
                    pillChoice(preset.title(isID: isID), selected: clarity == preset) {
                        viewModel.settingsStore.setLiquidGlassTransparency(preset.transparency)
                    }
                }
                if clarity != .clear {
                    smallButton("Reset") { viewModel.settingsStore.resetLiquidGlassTransparency() }
                }
            }

            segmentedRow(label("glassColour"), items: GlassColorMode.allCases, selected: viewModel.settings.glassColor, label: \.label) {
                viewModel.settings.glassColor = $0
            }
            if viewModel.settings.glassColor == .accent {
                Text(isID ? "Mengikuti warna aksen." : "Follows the accent colour.")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
            }
            if viewModel.settings.glassColor == .custom {
                swatchRow(isID ? "Warna" : "Colour", swatches: LumiSettings.accentSwatches, selectedHex: viewModel.settings.glassCustomHex) {
                    viewModel.settings.glassCustomHex = $0
                }
            }

            sliderRow(label("shine"), value: Binding(
                get: { viewModel.settings.glassShine },
                set: { viewModel.settings.glassShine = $0 }
            ), range: 0...1, step: 0.05, trailing: viewModel.settings.glassShine <= 0.01 ? "Off" : "\(Int((viewModel.settings.glassShine * 100).rounded()))%")

            Text(isID
                 ? "Kaca sengaja tidak sepenuhnya bening, dan selalu ada lapisan tipis agar teks tetap terbaca."
                 : "Glass stops short of fully clear, and keeps a light scrim so text stays readable.")
                .font(.system(size: 10))
                .foregroundStyle(palette.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var gradientControls: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 6) {
                    colorPickerChip(isID ? "Latar" : "Background", hex: Binding(get: { viewModel.settings.gradientCustom.base }, set: { viewModel.settings.gradientCustom.base = $0 }))
                    colorPickerChip(isID ? "Cahaya utama" : "Main glow", hex: Binding(get: { viewModel.settings.gradientCustom.a }, set: { viewModel.settings.gradientCustom.a = $0 }))
                    colorPickerChip(isID ? "Cahaya atas" : "Top glow", hex: Binding(get: { viewModel.settings.gradientCustom.b }, set: { viewModel.settings.gradientCustom.b = $0 }))
                    colorPickerChip(isID ? "Cahaya sudut" : "Corner glow", hex: Binding(get: { viewModel.settings.gradientCustom.c }, set: { viewModel.settings.gradientCustom.c = $0 }))
                }
            }

            let grainPct = Int(((viewModel.settings.gradientGrain / 0.6) * 100).rounded())
            sliderRow(label("grain"), value: Binding(
                get: { viewModel.settings.gradientGrain },
                set: { viewModel.settings.gradientGrain = $0 }
            ), range: 0...0.6, step: 0.02, trailing: viewModel.settings.gradientGrain <= 0.01 ? "Off" : "\(min(100, grainPct))%")
        }
    }

    // MARK: Resting pill

    var restingPillContent: some View {
        let eqChoice = EqualizerColorChoice(raw: viewModel.settings.eqColor)
        let isDefaultPosition = viewModel.settings.resolvedDockEdge == .top && abs(viewModel.settings.dockOffset) < 0.5
        return VStack(alignment: .leading, spacing: 8) {
            segmentedRow(label("idle"), items: IdleContentMode.allCases, selected: viewModel.settings.idle, label: \.label) {
                viewModel.settings.idle = $0
            }

            itemToggle("idleBars", isOn: Binding(get: { viewModel.settings.idleBars }, set: { viewModel.settings.idleBars = $0 }))

            choiceRow(label("eqStyle")) {
                ForEach(EqualizerStyle.allCases) { style in
                    let selected = viewModel.settings.eqStyle == style
                    Button {
                        viewModel.settings.eqStyle = style
                    } label: {
                        HStack(spacing: 4) {
                            // Preview animates only while it's the selected style and music plays (no idle loop).
                            EqualizerView(style: style, color: selected ? palette.onAccent : palette.text2, isAnimating: selected && viewModel.isMusicPlaying)
                                .frame(width: 16, height: 12)
                            Text(style.label)
                                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                        }
                        .foregroundStyle(selected ? palette.onAccent : palette.foreground)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(selected ? palette.accent : palette.pressed))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(style.label)
                }
            }

            choiceRow(label("eqColor")) {
                pillChoice(isID ? "Album" : "Album", selected: eqChoice == .album) { viewModel.settings.eqColor = EqualizerColorChoice.album.raw }
                pillChoice(isID ? "Aksen" : "Accent", selected: eqChoice == .accent) { viewModel.settings.eqColor = EqualizerColorChoice.accent.raw }
                pillChoice(isID ? "Kustom" : "Custom", selected: eqChoice.isCustom) {
                    if !eqChoice.isCustom { viewModel.settings.eqColor = LumiSettings.accentSwatches[1] }
                }
            }
            if case .custom(let hex) = eqChoice {
                swatchRow(isID ? "Warna" : "Colour", swatches: LumiSettings.accentSwatches, selectedHex: hex) { picked in
                    viewModel.settings.eqColor = EqualizerColorChoice.normalizedHex(picked) ?? hex
                }
                Text(isID ? "Warna kustom selalu dipakai, walau “Aksen mengikuti musik” aktif."
                          : "A custom colour always wins, even with “Match accent to music” on.")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
            }

            let textSizePct = Int(((viewModel.settings.clockSize / 15.0) * 100).rounded())
            sliderRow(label("clockSize"), value: Binding(
                get: { viewModel.settings.clockSize },
                set: { viewModel.settings.clockSize = $0 }
            ), range: 12...22, step: 1, trailing: viewModel.settings.clockSize == 15 ? "Default" : "\(textSizePct)%")

            sliderRow(label("lyricOffset"), value: Binding(
                get: { viewModel.settings.lyricOffset },
                set: { viewModel.settings.lyricOffset = $0 }
            ), range: -1.5...1.5, step: 0.05, trailing: String(format: "%+.2fs", viewModel.settings.lyricOffset))

            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(label("position"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.foreground)
                        Text(dockEdgeLabel(viewModel.settings.resolvedDockEdge))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.text3)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(palette.pressed))
                    }
                    Text(isID ? "Seret pil untuk memindahkannya; Reset mengembalikannya ke atas."
                              : "Drag the pill to move it; Reset puts it back at the top.")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 4) {
                        lumiLiteTag
                        Text(isID ? "Tempel magnetis ke 4 sisi layar, atau lepas di mana saja untuk melayang."
                                  : "Snaps magnetically to any of the 4 screen edges, or floats where you drop it.")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                smallButton("Reset", disabled: isDefaultPosition) { viewModel.resetPositionToNotch() }
            }

            itemToggle("hoverPeek", showDetail: false, isOn: Binding(get: { viewModel.settings.hoverPeek }, set: { viewModel.settings.hoverPeek = $0 }))
            if viewModel.settings.hoverPeek {
                sliderRow(
                    isID ? "Jeda hover" : "Dwell delay",
                    value: Binding(get: { viewModel.settings.hoverDwellDelay }, set: { viewModel.settings.hoverDwellDelay = $0 }),
                    range: NotchHoverPolicy.minDwellDelay...NotchHoverPolicy.maxDwellDelay,
                    step: 0.05,
                    trailing: String(format: "%.2fs", viewModel.settings.hoverDwellDelay)
                )
            }
            itemToggle("marquee", isOn: Binding(get: { viewModel.settings.lyricOverflowMarquee }, set: { viewModel.settings.lyricOverflowMarquee = $0 }))
        }
    }

    func dockEdgeLabel(_ edge: NotchDockEdge) -> String {
        switch edge {
        case .top: return isID ? "Atas" : "Top"
        case .bottom: return isID ? "Bawah" : "Bottom"
        case .left: return isID ? "Kiri" : "Left"
        case .right: return isID ? "Kanan" : "Right"
        }
    }

    // MARK: System pop-ups

    var systemPopupsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            itemToggle("popVolume", isOn: Binding(get: { viewModel.settings.popVolume }, set: { viewModel.settings.popVolume = $0 }))
            itemToggle("popBrightness", isOn: Binding(get: { viewModel.settings.popBrightness }, set: { viewModel.settings.popBrightness = $0 }))
            itemToggle("popLockKeys", isOn: Binding(get: { viewModel.settings.popLockKeys }, set: { viewModel.settings.popLockKeys = $0 }))
            itemToggle("popCharging", isOn: Binding(get: { viewModel.settings.popCharging }, set: { viewModel.settings.popCharging = $0 }))
        }
    }

    // MARK: Size

    var sizeContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            sliderRow(label("islandSize"), value: Binding(
                get: { viewModel.settings.scale },
                set: { viewModel.settings.scale = $0 }
            ), range: 0.8...1.4, step: 0.05, trailing: "\(Int((viewModel.settings.scale * 100).rounded()))%")

            sliderRow(label("cardWidth"), value: Binding(
                get: { viewModel.settings.cardW },
                set: { viewModel.settings.cardW = $0 }
            ), range: 400...490, step: 10, trailing: "\(Int(viewModel.settings.cardW)) pt")

            choiceRow(label("cardHeight")) {
                pillChoice(isID ? "Ikuti halaman" : "Fits the page", selected: viewModel.settings.cardFit) { viewModel.settings.cardFit = true }
                pillChoice(isID ? "Tetap" : "Fixed", selected: !viewModel.settings.cardFit) { viewModel.settings.cardFit = false }
            }

            if !viewModel.settings.cardFit {
                sliderRow(isID ? "Tinggi" : "Height", value: Binding(
                    get: { viewModel.settings.cardH },
                    set: { viewModel.settings.cardH = $0 }
                ), range: 220...430, step: 2, trailing: "\(Int(viewModel.settings.cardH)) pt")
            }
        }
    }

    // MARK: Motion

    var motionContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            segmentedRow(label("anim"), items: IslandAnimationStyle.allCases, selected: viewModel.settings.anim, label: \.label) {
                viewModel.settings.anim = $0
            }

            segmentedRow(label("chatAnim"), items: ChatAnimationStyle.allCases, selected: viewModel.settings.chatAnim, label: \.title) {
                viewModel.settings.chatAnim = $0
            }

            Text(label("pageAnim"))
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(TabAnimationStyle.allCases) { style in
                    pillChoice(style.label, selected: viewModel.settings.tabAnim == style) {
                        viewModel.settings.tabAnim = style
                        withAnimation(TabTransitions.animation(for: style)) {
                            motionPreviewToggle.toggle()
                        }
                    }
                }
            }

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

                smallButton("Replay", prominent: true) {
                    withAnimation(TabTransitions.animation(for: viewModel.settings.tabAnim)) {
                        motionPreviewToggle.toggle()
                    }
                }
            }
        }
    }
}
