import LumiLiteCore
import SwiftUI

private enum LumiSubTab: String, CaseIterable, Identifiable {
    case style = "Look"
    case behaviour = "Behaviour"
    case pill = "Pill"
    case preview = "Preview"
    var id: String { rawValue }
}

public struct LumiCustomizationTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var subTab: LumiSubTab = .style
    @State private var stageController = LumiMascotPlaybackController()
    @State private var selectedDeadlineTier: DeadlineUrgencyTier = .due1h
    @State private var cycleIndex: Int = 0
    @State private var showFineTune = false

    private static let stageCycleMoods: [LumiMascotMood] = [.hello, .delight, .laughing, .sleepy]
    private static let previewDeadlineTiers: [DeadlineUrgencyTier] = [
        .due3d, .due24h, .due12h, .due6h, .due3h, .due1h, .overdue, .submitted, .allClear
    ]
    private static let previewEmoteMoods: [LumiMascotMood] = [
        .hello, .delight, .sparkle, .focusStart, .focusDone, .sleepy
    ]
    private static let previewActs: [LumiMascotAct] = [
        .dance, .twirl, .trip, .chase, .nap, .cheer
    ]

    public var body: some View {
        VStack(spacing: 8) {
            headerPreview
            subTabPicker

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    switch subTab {
                    case .style:
                        lookSection
                    case .behaviour:
                        behaviourSection
                    case .pill:
                        pillSection
                    case .preview:
                        previewSection
                    }

                    HStack {
                        Button("Back to the original Lumi") {
                            viewModel.settingsStore.resetLumiLook()
                            viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.text2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(palette.raised))
                        Spacer()
                    }
                    .padding(.top, 2)
                }
                .padding(.bottom, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            stageController.isCalm = viewModel.settings.lumiCalm
            stageController.setVisible(true)
        }
        .onDisappear {
            stageController.setVisible(false)
            stageController.stopToIdle()
        }
        .onChange(of: viewModel.settings.lumiCalm) { _, newVal in
            stageController.isCalm = newVal
        }
    }

    // MARK: - Header (.lumi-top)

    private var headerPreview: some View {
        HStack(spacing: 10) {
            // Mini resting pill preview (1:1 pixel eyes)
            HStack(spacing: 10) {
                LumiPixelMascotView(
                    look: viewModel.settings.lumiLook,
                    height: 22,
                    body: false,
                    cursorOffset: viewModel.lumiCursorOffset,
                    isCalm: viewModel.settings.lumiCalm,
                    controller: stageController
                )
                .offset(x: CGFloat(viewModel.settings.lumiLook.x * 0.12), y: CGFloat(viewModel.settings.lumiLook.y * 0.4))

                if viewModel.settings.lumiClock {
                    Text(viewModel.formattedClock(viewModel.currentMinuteDate))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .frame(height: 36)
            .background(Capsule().fill(Color.black))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(palette.rim, lineWidth: 0.75))

            // Interactive 1:1 full-body pixel stage
            Button {
                cycleMood()
            } label: {
                ZStack {
                    LumiPixelMascotView(
                        look: viewModel.settings.lumiLook,
                        height: 40,
                        body: true,
                        centerBody: true,
                        cursorOffset: viewModel.lumiCursorOffset,
                        isCalm: viewModel.settings.lumiCalm,
                        controller: stageController
                    )
                }
                .padding(4)
                .frame(width: 64, height: 52, alignment: .center)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.raised))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(palette.rim.opacity(0.6), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Click to preview Lumi moods")

            Spacer()

            Toggle("", isOn: Binding(
                get: { viewModel.settings.lumi },
                set: { viewModel.settings.lumi = $0 }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private func cycleMood() {
        let next = Self.stageCycleMoods[cycleIndex % Self.stageCycleMoods.count]
        cycleIndex += 1
        stageController.play(mood: next, autoResetAfter: 3.2)
        viewModel.soundPlayer.play(.chirp, settings: viewModel.settings)
    }

    private var subTabPicker: some View {
        HStack(spacing: 4) {
            ForEach(LumiSubTab.allCases) { tab in
                let active = subTab == tab
                Button(tab.rawValue) {
                    subTab = tab
                    viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? palette.foreground : palette.text2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Capsule().fill(active ? palette.pressed : palette.raised))
            }
        }
    }

    // MARK: - Sub-Tab 1: Look

    private var lookSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 5 Quick Presets
            HStack(spacing: 5) {
                ForEach(LumiPreset.allCases) { preset in
                    let preview = LumiLook.from(preset: preset)
                    let isCurrent = viewModel.settings.lumiLook.shape == preview.shape
                        && viewModel.settings.lumiLook.colorHex.lowercased() == preview.colorHex.lowercased()
                        && viewModel.settings.lumiLook.bodyHex.lowercased() == preview.bodyHex.lowercased()
                    Button {
                        viewModel.settings.lumiLook.apply(preset: preset)
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 11, weight: isCurrent ? .semibold : .medium))
                            .foregroundStyle(isCurrent ? palette.onAccent : palette.foreground)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isCurrent ? palette.accent : palette.raised))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Eye shape
            HStack(spacing: 6) {
                Text("Eyes")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .frame(width: 54, alignment: .leading)
                ForEach(LumiEyeShape.allCases) { shape in
                    let active = viewModel.settings.lumiLook.shape == shape
                    Button(shape.label) {
                        viewModel.settings.lumiLook.shape = shape
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? palette.foreground : palette.text2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(active ? palette.pressed : palette.raised))
                }
            }

            // Eye colour (5 swatches + custom picker)
            HStack(spacing: 8) {
                Text("Eye tint")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .frame(width: 56, alignment: .leading)
                ForEach(LumiSettings.lumiEyeSwatches, id: \.self) { hex in
                    swatchDot(hex: hex, selected: viewModel.settings.lumiLook.colorHex.lowercased() == hex) {
                        viewModel.settings.lumiLook.colorHex = hex
                    }
                }
                ColorPicker("", selection: Binding(
                    get: { Color(hex: viewModel.settings.lumiLook.colorHex, fallback: .white) },
                    set: { viewModel.settings.lumiLook.colorHex = $0.hexString }
                ), supportsOpacity: false)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .padding(.leading, 2)
                Spacer(minLength: 0)
            }

            // Body colour (6 swatches + custom picker)
            HStack(spacing: 8) {
                Text("Body")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .frame(width: 56, alignment: .leading)
                ForEach(LumiSettings.lumiBodySwatches, id: \.self) { hex in
                    swatchDot(hex: hex, selected: viewModel.settings.lumiLook.bodyHex.lowercased() == hex) {
                        viewModel.settings.lumiLook.bodyHex = hex
                    }
                }
                ColorPicker("", selection: Binding(
                    get: { Color(hex: viewModel.settings.lumiLook.bodyHex, fallback: Color(hex: "#262843")) },
                    set: { viewModel.settings.lumiLook.bodyHex = $0.hexString }
                ), supportsOpacity: false)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .padding(.leading, 2)
                Spacer(minLength: 0)
            }

            // Collapsible Fine-Tune
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { showFineTune.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showFineTune ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Fine-tune size, spacing, tilt & glow")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(palette.text2)
            }
            .buttonStyle(.plain)

            if showFineTune {
                VStack(spacing: 6) {
                    compactSlider("Size", value: Binding(get: { viewModel.settings.lumiLook.size }, set: { viewModel.settings.lumiLook.size = $0 }), range: 0.6...1.5, step: 0.05, format: "%.2fx")
                    compactSlider("Spacing", value: Binding(get: { viewModel.settings.lumiLook.gap }, set: { viewModel.settings.lumiLook.gap = $0 }), range: -6...10, step: 1, format: "%.0f pt")
                    compactSlider("Tilt", value: Binding(get: { viewModel.settings.lumiLook.tilt }, set: { viewModel.settings.lumiLook.tilt = $0 }), range: -20...30, step: 1, format: "%.0f°")
                    compactSlider("Glow", value: Binding(get: { viewModel.settings.lumiLook.glow }, set: { viewModel.settings.lumiLook.glow = $0 }), range: 0...2, step: 0.1, format: "%.1f")
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
            }
        }
    }

    // MARK: - Sub-Tab 2: Behaviour

    private var behaviourSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Energy")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .frame(width: 90, alignment: .leading)
                ForEach(LumiEnergy.allCases) { item in
                    let active = viewModel.settings.lumiLook.lively == item
                    Button(item.label) {
                        viewModel.settings.lumiLook.lively = item
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? palette.onAccent : palette.foreground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(active ? palette.accent : palette.raised))
                }
            }

            HStack {
                Text("Cursor")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .frame(width: 90, alignment: .leading)
                ForEach(LumiCursorBehavior.allCases) { item in
                    let active = viewModel.settings.lumiLook.follow == item
                    Button(item.label) {
                        viewModel.settings.lumiLook.follow = item
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? palette.onAccent : palette.foreground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(active ? palette.accent : palette.raised))
                }
            }

            HStack(spacing: 6) {
                habitChip("Speaks up", isOn: Binding(get: { viewModel.settings.lumiNudges }, set: { viewModel.settings.lumiNudges = $0 }))
                habitChip("Wanders", isOn: Binding(get: { viewModel.settings.lumiLook.wander }, set: { viewModel.settings.lumiLook.wander = $0 }))
                habitChip("Sounds", isOn: Binding(get: { viewModel.settings.lumiLook.sounds }, set: { viewModel.settings.lumiLook.sounds = $0 }))
                habitChip("Calm", isOn: Binding(get: { viewModel.settings.lumiCalm }, set: { viewModel.settings.lumiCalm = $0 }))
            }

            HStack {
                Text("She calls you")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.text2)
                TextField("Your name (max 24)", text: Binding(
                    get: { viewModel.settings.callMe },
                    set: { viewModel.settingsStore.setCallMe($0) }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(palette.foreground)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
            }
        }
    }

    // MARK: - Sub-Tab 3: Pill

    private var pillSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            compactSlider("Horizontal X", value: Binding(get: { viewModel.settings.lumiLook.x }, set: { viewModel.settings.lumiLook.x = $0 }), range: -60...60, step: 1, format: "%.0f pt")
            compactSlider("Vertical Y", value: Binding(get: { viewModel.settings.lumiLook.y }, set: { viewModel.settings.lumiLook.y = $0 }), range: -6...6, step: 1, format: "%.0f pt")

            Toggle("Time beside her", isOn: Binding(
                get: { viewModel.settings.lumiClock },
                set: { viewModel.settings.lumiClock = $0 }
            ))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(palette.foreground)
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    // MARK: - Sub-Tab 4: Deadline & Emote Simulator

    private var previewSection: some View {
        let isID = viewModel.settings.language == .id
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isID ? "Kartu Briefing Harian" : "Daily Briefing Card")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Spacer()
                Button(isID ? "Preview Briefing" : "Preview Briefing") {
                    viewModel.presentBriefing(kind: .hello, isPreview: true)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(ThemePalette.info))
            }

            HStack {
                Text(isID ? "Simulasi State Deadline" : "Deadline State Simulator")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Spacer()
                Button(isID ? "Test di Notch" : "Test in Notch") {
                    viewModel.soundPlayer.play(.chirp, settings: viewModel.settings)
                    viewModel.simulateDeadlineAlert(selectedDeadlineTier, showInNotch: true)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(palette.accent))
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(Self.previewDeadlineTiers) { tier in
                    let active = selectedDeadlineTier == tier
                    Button {
                        selectedDeadlineTier = tier
                        stageController.play(mood: tier.effectiveMood(isCalm: viewModel.settings.lumiCalm), autoResetAfter: 5.2)
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color(hex: tier.tintHex))
                                .frame(width: 6, height: 6)
                            Text(tier.displayName(language: viewModel.settings.language))
                                .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(active ? palette.onAccent : palette.foreground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(active ? palette.accent : palette.raised))
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(isID ? "Emote & Aksi Karakter" : "Character Emotes & Acts")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.foreground)
                .padding(.top, 2)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(Self.previewEmoteMoods) { mood in
                    Button(mood.label) {
                        stageController.play(mood: mood, autoResetAfter: mood.defaultDurationSeconds)
                        viewModel.soundPlayer.play(.chirp, settings: viewModel.settings)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.foreground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                }

                ForEach(Self.previewActs) { act in
                    Button(act.label) {
                        stageController.play(act: act)
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.foreground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                }
            }
        }
    }

    // MARK: - Helpers

    private func swatchDot(hex: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 18, height: 18)
                .overlay(
                    Circle().stroke(selected ? palette.accent : palette.rim, lineWidth: selected ? 2 : 0.75)
                )
        }
        .buttonStyle(.plain)
    }

    private func habitChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button(title) {
            isOn.wrappedValue.toggle()
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: isOn.wrappedValue ? .semibold : .medium))
        .foregroundStyle(isOn.wrappedValue ? palette.onAccent : palette.text2)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(isOn.wrappedValue ? palette.accent : palette.raised))
    }

    private func compactSlider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, format: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.text2)
                .frame(width: 72, alignment: .leading)
            Slider(value: value, in: range, step: step)
                .tint(palette.accent)
            Text(String(format: format, value.wrappedValue))
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(palette.text2)
                .frame(width: 44, alignment: .trailing)
        }
    }
}
