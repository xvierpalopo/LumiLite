import LumiLiteCore
import SwiftUI

// Sound and calls (Sound; Calls lives in CallsSettingsView) · Pages · Privacy (Study and focus, Chat privacy, Clipboard privacy).
extension SettingsTabView {
    // MARK: Sound

    var soundContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            choiceRow(label("soundEffects")) {
                pillChoice(isID ? "Bisu" : "Mute", selected: !viewModel.settings.uiSounds) {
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

            sliderRow(label("soundVolume"), value: Binding(
                get: { viewModel.settings.soundVolume },
                set: { viewModel.settings.soundVolume = $0 }
            ), range: 0...1, step: 0.05, trailing: "\(Int((viewModel.settings.soundVolume * 100).rounded()))%")

            itemToggle("keyboardSounds", isOn: Binding(get: { viewModel.settings.typingSounds }, set: { viewModel.settings.typingSounds = $0 }))

            // PeopleCoordinator plays the ping for incoming DMs/group messages only when this is on.
            itemToggle("messageSound", isOn: Binding(
                get: { viewModel.settings.messageSound },
                set: { on in
                    viewModel.settings.messageSound = on
                    if on { viewModel.previewMessageSound() }
                }
            ))
        }
    }

    // MARK: Pages

    var pagesContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(NavGroup.allCases) { group in
                if group != .settings {
                    VStack(alignment: .leading, spacing: 4) {
                        subheading(group.title(language: viewModel.settings.language))
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                            if group == .campus {
                                ForEach(campusSubPagesForSettings) { sub in
                                    pageToggle(
                                        title: sub.title(isID: isID),
                                        symbol: sub.symbolName,
                                        extra: sub.isLumiLiteExtra,
                                        isOn: Binding(
                                            get: { viewModel.settings.isCampusSubPageVisible(sub) },
                                            set: { viewModel.settings.setCampusSubPage(sub, visible: $0) }
                                        )
                                    )
                                }
                            } else {
                                ForEach(group.dockPages) { page in
                                    pageToggle(
                                        title: page.title(language: viewModel.settings.language),
                                        symbol: page.symbolName,
                                        extra: false,
                                        isOn: Binding(
                                            get: { viewModel.settings.isPageVisible(page) },
                                            set: { viewModel.settingsStore.setPageVisible(page, visible: $0) }
                                        ),
                                        disabled: page.isAlwaysVisible
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Campus pages offered for the active campus (Exams = Fasilkom SIBANGKU; Inbox/Grades/Forum where Moodle exists).
    private var campusSubPagesForSettings: [CampusSubPage] {
        CampusSubPage.visiblePages(campus: viewModel.settings.campusProfile, uiFacultyMode: viewModel.settings.uiFacultyMode)
    }

    private func pageToggle(title: String, symbol: String, extra: Bool, isOn: Binding<Bool>, disabled: Bool = false) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10.5))
                .foregroundStyle(isOn.wrappedValue ? palette.accent : palette.text3)
                .frame(width: 14)
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.foreground)
                .lineLimit(1)
            if extra {
                Circle().fill(palette.accent).frame(width: 4, height: 4).help("Lumi Lite")
            }
            Spacer(minLength: 0)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(disabled)
                .accessibilityLabel(title)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed.opacity(0.6)))
    }

    // MARK: Study and focus

    var studyFocusContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            itemToggle("focusMute", isOn: Binding(get: { viewModel.settings.focusMute }, set: { viewModel.settings.focusMute = $0 }))
            itemToggle("nextClass", isOn: Binding(get: { viewModel.settings.classPill }, set: { viewModel.settings.classPill = $0 }))
            itemToggle("classMode", isOn: Binding(get: { viewModel.settings.classMode }, set: { viewModel.settings.classMode = $0 }))
            itemToggle("urgentDeadlines", isOn: Binding(get: { viewModel.settings.deadlineAlert }, set: { viewModel.settings.deadlineAlert = $0 }))
            itemToggle("wellbeing", isOn: Binding(get: { viewModel.settings.wellbeing }, set: { viewModel.settings.wellbeing = $0 }))
            // Same switch as People › Profile and Ranks: gates presence label/since/todayMin, study_days and sessions.
            itemToggle("shareStudy", isOn: Binding(
                get: { viewModel.socialCoordinator.shareStudyEnabled },
                set: { on in Task { await viewModel.socialCoordinator.setShareStudy(on) } }
            ))
        }
    }

    // MARK: Chat privacy

    var chatPrivacyContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            itemToggle("readReceipts", isOn: Binding(
                get: { viewModel.settings.readReceipts },
                set: { viewModel.setReadReceipts($0) }
            ))
        }
    }

    // MARK: Clipboard privacy

    var clipboardPrivacyContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            itemToggle("clipPaused", isOn: Binding(get: { viewModel.settings.clipPaused }, set: { viewModel.settings.clipPaused = $0 }))
            itemToggle("clipMask", isOn: Binding(get: { viewModel.settings.clipMask }, set: { viewModel.settings.clipMask = $0 }))
            itemToggle("clipSkipSecrets", isOn: Binding(get: { viewModel.settings.clipSkipSecrets }, set: { viewModel.settings.clipSkipSecrets = $0 }))

            choiceRow(label("clipClear")) {
                ForEach([(0, "Off"), (1, "1m"), (5, "5m"), (15, "15m"), (60, "1h")], id: \.0) { mins, text in
                    pillChoice(text, selected: viewModel.settings.clipAutoClear == mins) {
                        viewModel.settings.clipAutoClear = mins
                    }
                }
            }
        }
    }
}
