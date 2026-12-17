import AppKit
import LumiLiteCore
import SwiftUI

// General category: General group (+ Campus & accounts ➕) and Updates.
extension SettingsTabView {
    var generalContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            segmentedRow(label("language"), items: AppLanguage.allCases, selected: viewModel.settings.language, label: \.label) {
                viewModel.settings.language = $0
            }

            itemToggle("openAtLogin", isOn: Binding(
                get: { launchAtLogin },
                set: { newValue in
                    // SMAppService: read back the real state so a refused change never shows as on.
                    _ = LaunchAtLoginManager.setEnabled(newValue)
                    launchAtLogin = LaunchAtLoginManager.isEnabled
                }
            ))

            HStack(alignment: .top, spacing: 8) {
                rowLabel(label("setupGuide"), detail: detail("setupGuide"))
                Spacer(minLength: 4)
                smallButton(isID ? "Atur" : "Set up") {
                    if isFullscreen { FullscreenPageController.shared.dismiss() }
                    viewModel.startAccountSetup()
                }
                smallButton(isID ? "Tur" : "Tour", prominent: true) {
                    if isFullscreen { FullscreenPageController.shared.dismiss() }
                    viewModel.startTour()
                }
            }

            subheading(label("campusAccounts").uppercased())
            campusAccountsContent

            Divider().overlay(palette.rim.opacity(0.5))

            HStack(alignment: .top, spacing: 8) {
                rowLabel(label("catchUp"), detail: detail("catchUp"))
                Spacer(minLength: 4)
                smallButton(isID ? "Pratinjau" : "Preview") {
                    if isFullscreen { FullscreenPageController.shared.dismiss() }
                    viewModel.presentBriefing(kind: .hello, isPreview: true)
                }
                Toggle("", isOn: Binding(get: { viewModel.settings.catchUp }, set: { viewModel.settings.catchUp = $0 }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .accessibilityLabel(label("catchUp"))
            }
            itemToggle("sceleAutoTodo", isOn: Binding(get: { viewModel.settings.sceleAutoTodo }, set: { viewModel.settings.sceleAutoTodo = $0 }))
            itemToggle("studyPlan", isOn: Binding(get: { viewModel.settings.studyPlan }, set: { viewModel.settingsStore.setStudyPlan($0) }))

            itemToggle("lumi", isOn: Binding(get: { viewModel.settings.lumi }, set: { viewModel.settings.lumi = $0 }))
            if viewModel.settings.lumi {
                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                VStack(alignment: .leading, spacing: 8) {
                    itemToggle("lumiClock", isOn: Binding(get: { viewModel.settings.lumiClock }, set: { viewModel.settings.lumiClock = $0 }))
                    itemToggle("calm", isOn: Binding(
                        get: { reduceMotion || viewModel.settings.lumiCalm },
                        set: { if !reduceMotion { viewModel.settings.lumiCalm = $0 } }
                    ))
                    .disabled(reduceMotion)
                    HStack {
                        Text(label("callMe"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.foreground)
                        TextField(isID ? "Namamu" : "Your name", text: Binding(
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
                }
                .padding(.leading, 10)
            }

            itemToggle("hideFullscreen", isOn: Binding(get: { viewModel.settings.hideInFullscreen }, set: { viewModel.settings.hideInFullscreen = $0 }))
            itemToggle("smartMode", isOn: Binding(get: { viewModel.settings.smartMode }, set: { viewModel.settings.smartMode = $0 }))
            itemToggle("clock24", isOn: Binding(get: { viewModel.settings.clock24 }, set: { viewModel.settings.clock24 = $0 }))
            itemToggle("fahrenheit", isOn: Binding(get: { viewModel.settings.fahrenheit }, set: { viewModel.settings.fahrenheit = $0 }))
            toggleRow(
                label("weatherAlerts"),
                detail: (detail("weatherAlerts") ?? "") + (isID ? ". Ensemble BMKG + 6 model Open-Meteo." : ". BMKG + 6 Open-Meteo models ensemble."),
                isOn: Binding(get: { viewModel.settings.weatherAlerts }, set: { viewModel.settings.weatherAlerts = $0 })
            )

            let screenCount = NSScreen.screens.count
            if screenCount > 1 || viewModel.settings.monitor > 0 {
                choiceRow(leading: { rowLabel(label("monitor"), detail: detail("monitor")) }) {
                    pillChoice(isID ? "Layar utama" : "Main screen", selected: viewModel.settings.monitor == 0) {
                        viewModel.settings.monitor = 0
                    }
                    ForEach(1...max(screenCount, 1), id: \.self) { idx in
                        pillChoice(isID ? "Layar \(idx)" : "Screen \(idx)", selected: viewModel.settings.monitor == idx) {
                            viewModel.settings.monitor = idx
                        }
                    }
                }
            }
        }
    }

    // MARK: - Campus & accounts (Lumi Lite extra, moved unchanged from the old flat list)

    var campusAccountsContent: some View {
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
                        if isFullscreen { FullscreenPageController.shared.dismiss() }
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
                            if isFullscreen { FullscreenPageController.shared.dismiss() }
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
}
