import AppKit
import LumiLiteCore
import SwiftUI

/// Lumi Settings (`cL`): coloured sidebar with 5 categories (General · Appearance · Sound and calls · Pages · Privacy)
/// holding 14 card groups, plus "Search settings" across all of them. Structure comes from `SettingsCatalog`;
/// group bodies live in the `SettingsTabView+*.swift` extensions.
public struct SettingsTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette
    let isFullscreen: Bool

    @State var searchQuery: String = ""
    @State var selectedCategory: SettingsCategoryID = .general
    @State var launchAtLogin: Bool = false
    @State var motionPreviewToggle: Bool = false
    @State var showCampusPicker: Bool = false
    @State var pickerUIFaculty: UIFacultyMode = .fasilkom
    @State var pendingSwitchMachine: CampusSwitchConfirmationStateMachine? = nil

    public init(viewModel: NotchViewModel, palette: ThemePalette, isFullscreen: Bool = false) {
        self.viewModel = viewModel
        self.palette = palette
        self.isFullscreen = isFullscreen
    }

    var isID: Bool { viewModel.settings.language == .id }

    public var body: some View {
        VStack(spacing: 8) {
            searchBar
            HStack(alignment: .top, spacing: 8) {
                if searchResults == nil {
                    sidebar
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        if let results = searchResults {
                            searchContent(results)
                        } else {
                            categoryContent(selectedCategory)
                        }
                    }
                    .padding(.bottom, 20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task {
            launchAtLogin = LaunchAtLoginManager.isEnabled
        }
    }

    // MARK: - Search

    private var searchResults: [(SettingsGroup, [SettingsItem])]? {
        SettingsCatalog.orderedSearchGroups(searchQuery)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text3)
            TextField(isID ? "Cari pengaturan" : "Search settings", text: $searchQuery)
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
                .accessibilityLabel(isID ? "Hapus pencarian" : "Clear search")
            }
            fullscreenButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
    }

    /// Lumi Settings fullscreen toggle (same panel as Calendar/Prompter; Esc closes).
    private var fullscreenButton: some View {
        Button {
            if isFullscreen {
                FullscreenPageController.shared.dismiss()
            } else {
                FullscreenPageController.shared.present(.settings, viewModel: viewModel)
            }
        } label: {
            Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.text2)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isFullscreen ? (isID ? "Keluar layar penuh (Esc)" : "Exit fullscreen (Esc)") : (isID ? "Layar penuh" : "Fullscreen"))
    }

    @ViewBuilder
    private func searchContent(_ results: [(SettingsGroup, [SettingsItem])]) -> some View {
        if results.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18))
                    .foregroundStyle(palette.text3)
                Text(isID ? "Tidak ada pengaturan yang cocok dengan “\(searchQuery.trimmingCharacters(in: .whitespaces))”"
                          : "No settings match “\(searchQuery.trimmingCharacters(in: .whitespaces))”")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
        } else {
            let matchedQuit = results.contains { _, items in items.contains { $0.id == "quit" } }
            ForEach(results, id: \.0.id) { group, items in
                groupCard(group, matched: items)
            }
            if matchedQuit {
                leaveButton
            }
        }
    }

    // MARK: - Sidebar (5 coloured categories)

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsCatalog.categories) { category in
                let selected = category.id == selectedCategory
                Button {
                    selectedCategory = category.id
                    viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: category.symbol)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(hex: category.colorHex)))
                        Text(category.title(isID: isID))
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? palette.foreground : palette.text2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .allowsTightening(true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? palette.pressed : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .frame(width: CGFloat(SettingsCatalog.recommendedSidebarWidth))
    }

    // MARK: - Category page

    @ViewBuilder
    private func categoryContent(_ category: SettingsCategoryID) -> some View {
        ForEach(SettingsCatalog.visibleGroups(in: category)) { group in
            groupCard(group, matched: nil)
        }
        if category == .general {
            leaveButton
        }
    }

    private var leaveButton: some View {
        Button {
            NSApplication.shared.terminate(nil)
        } label: {
            HStack {
                Image(systemName: "power")
                Text(isID ? "Keluar dari Lumi" : "Leave Lumi")
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(palette.dangerColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.dangerColor.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Group card

    private func groupCard(_ group: SettingsGroup, matched: [SettingsItem]?) -> some View {
        let hint = group.hint(isID: isID)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(group.title(isID: isID))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                        if matched != nil {
                            Text(SettingsCatalog.category(group.category).title(isID: isID))
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color(hex: SettingsCatalog.category(group.category).colorHex))
                        }
                    }
                    if !hint.isEmpty {
                        Text(hint)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text3)
                            .lineLimit(1)
                    }
                    if let matched, !matched.isEmpty {
                        Text(matched.map { $0.title(isID: isID) }.joined(separator: " · "))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.accent)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
                if group.id == .size {
                    Button(isID ? "Reset" : "Reset") {
                        viewModel.settingsStore.resetSize()
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    }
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

            Divider().overlay(palette.rim.opacity(0.6))
            groupBody(group.id)
                .padding(10)
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.raised))
    }

    @ViewBuilder
    private func groupBody(_ id: SettingsGroupID) -> some View {
        switch id {
        case .general: generalContent
        case .experiments: EmptyView()
        case .updates: UpdatesSettingsView(checker: SettingsServices.updateChecker, palette: palette, isID: isID)
        case .appearance: appearanceContent
        case .restingPill: restingPillContent
        case .systemPopups: systemPopupsContent
        case .size: sizeContent
        case .motion: motionContent
        case .sound: soundContent
        case .calls: CallsSettingsView(viewModel: viewModel, palette: palette)
        case .pages: pagesContent
        case .studyAndFocus: studyFocusContent
        case .chatPrivacy: chatPrivacyContent
        case .clipboardPrivacy: clipboardPrivacyContent
        }
    }

    // MARK: - Shared controls

    /// Localised catalog title for an item id (search index and labels never drift apart).
    func label(_ itemID: String) -> String {
        SettingsCatalog.items.first { $0.id == itemID }?.title(isID: isID) ?? itemID
    }

    func detail(_ itemID: String) -> String? {
        let text = SettingsCatalog.items.first { $0.id == itemID }?.detail(isID: isID) ?? ""
        return text.isEmpty ? nil : text
    }

    func rowLabel(_ title: String, detail: String? = nil, extra: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.foreground)
                if extra { lumiLiteTag }
            }
            if let detail {
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var lumiLiteTag: some View {
        Text("Lumi Lite")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1)
            .background(Capsule().fill(palette.accent.opacity(0.16)))
    }

    func toggleRow(_ title: String, detail: String? = nil, extra: Bool = false, isOn: Binding<Bool>) -> some View {
        HStack(alignment: detail == nil ? .center : .top, spacing: 8) {
            rowLabel(title, detail: detail, extra: extra)
            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel(title)
        }
    }

    /// Toggle for a catalog item: label + description come from `SettingsCatalog`.
    func itemToggle(_ itemID: String, showDetail: Bool = true, isOn: Binding<Bool>) -> some View {
        let item = SettingsCatalog.items.first { $0.id == itemID }
        return toggleRow(label(itemID), detail: showDetail ? detail(itemID) : nil, extra: item?.isLumiLiteExtra ?? false, isOn: isOn)
    }

    func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, trailing: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
                .frame(width: 78, alignment: .leading)
            Slider(value: value, in: range, step: step)
                .tint(palette.accent)
                .accessibilityLabel(title)
            Text(trailing)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(palette.text2)
                .frame(width: 46, alignment: .trailing)
        }
    }

    func segmentedRow<T: Identifiable & Equatable>(
        _ title: String,
        items: [T],
        selected: T,
        label keyPath: KeyPath<T, String>,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        choiceRow(title) {
            ForEach(items) { item in
                pillChoice(item[keyPath: keyPath], selected: item == selected) {
                    onSelect(item)
                }
            }
        }
    }

    /// Label + a run of choices on one line; when the column is too narrow the label moves above them.
    func choiceRow<Leading: View, Choices: View>(@ViewBuilder leading: () -> Leading, @ViewBuilder choices: () -> Choices) -> some View {
        let leadingView = leading()
        let choiceViews = choices()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                leadingView
                Spacer(minLength: 4)
                choiceViews
            }
            VStack(alignment: .leading, spacing: 4) {
                leadingView
                HStack(spacing: 4) { choiceViews }
            }
        }
    }

    func choiceRow<Choices: View>(_ title: String, @ViewBuilder choices: () -> Choices) -> some View {
        choiceRow(leading: {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }, choices: choices)
    }

    func pillChoice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? palette.onAccent : palette.foreground)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(selected ? palette.accent : palette.pressed))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    func smallButton(_ title: String, prominent: Bool = false, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(prominent ? palette.onAccent : palette.foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(prominent ? palette.accent : palette.pressed))
            .opacity(disabled ? 0.45 : 1)
            .disabled(disabled)
    }

    func swatchRow(_ title: String, swatches: [String], selectedHex: String, onSelect: @escaping (String) -> Void) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
            Spacer(minLength: 2)
            ForEach(swatches, id: \.self) { hex in
                let isSelected = selectedHex.lowercased() == hex.lowercased()
                Button {
                    onSelect(hex)
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 15, height: 15)
                        .overlay(Circle().stroke(isSelected ? palette.foreground : palette.rim, lineWidth: isSelected ? 2 : 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hex)
            }
            ColorPicker("", selection: Binding(
                get: { Color(hex: selectedHex) },
                set: { onSelect($0.hexString) }
            ), supportsOpacity: false)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help(isID ? "Warna kustom" : "Custom colour")
        }
    }

    func colorPickerChip(_ title: String, hex: Binding<String>) -> some View {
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

    func subheading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(palette.text3)
            .padding(.top, 2)
    }
}

/// App-lifetime services the Settings page uses (kept outside the view so a check survives page switches).
@MainActor
enum SettingsServices {
    static let updateChecker = UpdateChecker()
}
