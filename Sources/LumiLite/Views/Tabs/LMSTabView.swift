import AppKit
import LumiLiteCore
import SwiftUI

private enum LMSAuthInputMode: String, CaseIterable, Identifiable {
    case credentials
    case securityKey
    var id: String { rawValue }
}

private enum UIEmasAuthInputMode: String, CaseIterable, Identifiable {
    case credentials
    case securityKey
    case webView
    var id: String { rawValue }
}

public struct LMSTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    // Generic Moodle (UGM eLOK) form state
    @State private var authMode: LMSAuthInputMode = .credentials
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var securityKey: String = ""

    // UI (SCELE + EMAS 3) form state
    @State private var showUIAccounts: Bool = false
    @State private var sceleAuthMode: LMSAuthInputMode = .credentials
    @State private var sceleUsername: String = ""
    @State private var scelePassword: String = ""
    @State private var sceleSecurityKey: String = ""
    @State private var emasAuthMode: UIEmasAuthInputMode = .credentials
    @State private var emasUsername: String = ""
    @State private var emasPassword: String = ""
    @State private var emasSecurityKey: String = ""

    // Shared UI state
    @State private var showMascotPreviewStrip: Bool = false
    @State private var previewTier: DeadlineUrgencyTier = .due1h
    @State private var showITBSources: Bool = false

    private static let quickTiers: [DeadlineUrgencyTier] = [
        .due24h, .due6h, .due1h, .overdue, .submitted
    ]

    public init(viewModel: NotchViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    public var body: some View {
        let isID = viewModel.settings.language == .id
        let campus = viewModel.settings.campusProfile

        if campus == .ui, let uiProvider = viewModel.uiLMSProvider {
            uiBody(provider: uiProvider, isID: isID)
        } else if campus == .itb, let itbProvider = viewModel.itbLMSProvider {
            itbBody(provider: itbProvider, isID: isID)
        } else if let provider = viewModel.moodleLMSProvider {
            VStack(alignment: .leading, spacing: 8) {
                headerRow(provider: provider, campus: campus, isID: isID)

                if provider.isConnected {
                    connectedBody(provider: provider, isID: isID)
                } else {
                    disconnectedBody(provider: provider, campus: campus, isID: isID)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: - Mini Active Campus Badge (Jump to Settings -> Campus & Accounts)

    private func miniCampusBadge(campus: CampusProfile, isID: Bool) -> some View {
        let label: String = {
            if campus == .ui {
                return viewModel.settings.uiFacultyMode == .fasilkom
                    ? "UI · Fasilkom"
                    : (isID ? "UI · Lainnya" : "UI · Other")
            }
            return campus.shortName
        }()

        return Button {
            viewModel.openCampusSettings()
        } label: {
            HStack(spacing: 4) {
                CampusLogoView(campusID: campus.logoID, size: 15)
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(palette.text3)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                Capsule()
                    .fill(palette.raised)
                    .overlay(Capsule().stroke(palette.rim, lineWidth: 0.6))
            )
        }
        .buttonStyle(.plain)
        .help(isID ? "Buka pengaturan profil & ganti kampus" : "Open campus profile & switch settings")
    }

    // MARK: - UI Aggregated LMS Body (SCELE + EMAS 3)

    private func uiBody(provider: UIAggregatedLMSProvider, isID: Bool) -> some View {
        let showingAccounts = showUIAccounts || !provider.isConnected

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                miniCampusBadge(campus: .ui, isID: isID)

                Text(provider.providerName)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if provider.isConnected && !showingAccounts {
                    Button {
                        Task { await provider.syncIfConnected(force: true) }
                    } label: {
                        if provider.isSyncing {
                            ProgressView()
                                .controlSize(.mini)
                                .frame(width: 22, height: 22)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.foreground)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(palette.raised))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(provider.isSyncing)
                    .help(isID ? "Sinkronkan sekarang" : "Refresh deadlines")
                }

                HStack(spacing: 3) {
                    Button(isID ? "Tenggat" : "Deadlines") {
                        showUIAccounts = false
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: !showingAccounts ? .semibold : .medium))
                    .foregroundStyle(!showingAccounts ? palette.onAccent : palette.text2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(!showingAccounts ? palette.accent : palette.raised))

                    Button(isID ? "Akun" : "Accounts") {
                        showUIAccounts = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: showingAccounts ? .semibold : .medium))
                    .foregroundStyle(showingAccounts ? palette.onAccent : palette.text2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(showingAccounts ? palette.accent : palette.raised))
                }
            }

            if showingAccounts {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(provider.sourceStatuses) { status in
                            switch status.source {
                            case .scele:
                                uiSceleSourceCard(provider: provider, status: status, isID: isID)
                            case .emas3:
                                uiEmas3SourceCard(provider: provider, status: status, isID: isID)
                            }
                        }

                        SecurityTrustBannerView(
                            campus: .ui,
                            uiFacultyMode: viewModel.settings.uiFacultyMode,
                            palette: palette,
                            language: viewModel.settings.language
                        )

                        previewDisclosure(isID: isID)
                    }
                    .padding(.bottom, 12)
                }
            } else {
                uiDeadlinesBody(provider: provider, isID: isID)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func uiSceleSourceCard(
        provider: UIAggregatedLMSProvider,
        status: UILMSSourceStatus,
        isID: Bool
    ) -> some View {
        let scele = provider.scele
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("SCELE UI")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.foreground)
                        sourceRoleBadge(isPrimary: status.isPrimary, isID: isID)
                    }
                    Text("scele.cs.ui.ac.id")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(palette.text3)
                }

                Spacer(minLength: 4)

                genericStatusPill(state: scele.connectionState, isID: isID)

                if !status.isPrimary {
                    Toggle("", isOn: Binding(
                        get: { viewModel.settings.isUISceleActive },
                        set: { viewModel.setUILMSSource(.scele, enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }
            }

            if status.isEnabled {
                if scele.isConnected {
                    HStack(spacing: 6) {
                        Text("\(scele.deadlines.count) \(isID ? "tugas" : "items")")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.text2)

                        if let synced = scele.lastSyncedAt {
                            Text("· \(synced.formatted(date: .omitted, time: .shortened))")
                                .font(.system(size: 9.5))
                                .foregroundStyle(palette.text3)
                        }

                        Spacer(minLength: 4)

                        Button {
                            Task { await scele.syncIfConnected(force: true) }
                        } label: {
                            HStack(spacing: 4) {
                                if scele.isSyncing {
                                    ProgressView().controlSize(.mini)
                                }
                                Text(isID ? "Sinkron" : "Sync")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(palette.accent))
                        }
                        .buttonStyle(.plain)
                        .disabled(scele.isSyncing)

                        Button(isID ? "Putuskan" : "Disconnect") {
                            Task {
                                await provider.disconnect(source: .scele)
                                scelePassword = ""
                                sceleSecurityKey = ""
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ThemePalette.danger)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(ThemePalette.danger.opacity(0.14)))
                    }
                } else {
                    HStack(spacing: 4) {
                        modeButton(
                            title: isID ? "Kredensial" : "Credentials",
                            selected: sceleAuthMode == .credentials
                        ) { sceleAuthMode = .credentials }

                        modeButton(
                            title: "Security Key",
                            selected: sceleAuthMode == .securityKey
                        ) { sceleAuthMode = .securityKey }
                    }

                    if sceleAuthMode == .credentials {
                        TextField("Username SSO UI", text: $sceleUsername)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed))

                        SecureField(isID ? "Kata sandi SSO UI" : "SSO UI Password", text: $scelePassword)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed))
                            .onSubmit { submitSceleCredentials(scele) }

                        Button {
                            submitSceleCredentials(scele)
                        } label: {
                            HStack(spacing: 4) {
                                if scele.isSyncing { ProgressView().controlSize(.mini) }
                                Text(isID ? "Hubungkan SCELE" : "Connect SCELE")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(palette.accent))
                        }
                        .buttonStyle(.plain)
                        .disabled(scele.isSyncing || sceleUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || scelePassword.isEmpty)
                    } else {
                        SecureField(
                            isID ? "Tempel Security Key SCELE..." : "Paste SCELE Security Key...",
                            text: $sceleSecurityKey
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(palette.foreground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed))
                        .onSubmit { submitSceleToken(scele) }

                        HStack(spacing: 6) {
                            Button {
                                submitSceleToken(scele)
                            } label: {
                                HStack(spacing: 4) {
                                    if scele.isSyncing { ProgressView().controlSize(.mini) }
                                    Text(isID ? "Hubungkan Token" : "Connect Token")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(palette.onAccent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(palette.accent))
                            }
                            .buttonStyle(.plain)
                            .disabled(scele.isSyncing || sceleSecurityKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Button {
                                NSWorkspace.shared.open(scele.securityKeyGuideURL)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.system(size: 10))
                                    Text(isID ? "Buka Security Keys" : "Open Keys")
                                        .font(.system(size: 10.5, weight: .medium))
                                }
                                .foregroundStyle(palette.foreground)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(palette.pressed))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let err = scele.lastError {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(err)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(ThemePalette.danger)
                                .fixedSize(horizontal: false, vertical: true)
                            if scele.lastErrorSuggestsSecurityKey && sceleAuthMode != .securityKey {
                                Button(isID ? "Gunakan Security Key saja →" : "Switch to Security Key →") {
                                    sceleAuthMode = .securityKey
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(ThemePalette.info)
                            }
                        }
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ThemePalette.danger.opacity(0.12)))
                    }
                }
            } else {
                Text(isID ? "Aktifkan toggle untuk menggabungkan tugas SCELE." : "Enable toggle to include SCELE assignments.")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.raised)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(palette.rim, lineWidth: 0.7))
        )
        .opacity(status.isEnabled ? 1.0 : 0.72)
    }

    private func uiEmas3SourceCard(
        provider: UIAggregatedLMSProvider,
        status: UILMSSourceStatus,
        isID: Bool
    ) -> some View {
        let emas3 = provider.emas3
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("EMAS 3 UI")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(palette.foreground)
                        sourceRoleBadge(isPrimary: status.isPrimary, isID: isID)
                    }
                    Text("emas3.ui.ac.id")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(palette.text3)
                }

                Spacer(minLength: 4)

                genericStatusPill(state: emas3.connectionState, isID: isID)

                if !status.isPrimary {
                    Toggle("", isOn: Binding(
                        get: { viewModel.settings.isUIEmas3Active },
                        set: { viewModel.setUILMSSource(.emas3, enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }
            }

            if status.isEnabled {
                if emas3.isConnected {
                    HStack(spacing: 6) {
                        Text("\(emas3.deadlines.count) \(isID ? "tugas" : "items")")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.text2)

                        if let authMode = emas3.activeAuthMode {
                            Text(authMode == .ephemeralWebView ? "SSO WebView" : "REST Token")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(palette.text2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(palette.pressed))
                        }

                        if let synced = emas3.lastSyncedAt {
                            Text("· \(synced.formatted(date: .omitted, time: .shortened))")
                                .font(.system(size: 9.5))
                                .foregroundStyle(palette.text3)
                        }

                        Spacer(minLength: 4)

                        Button {
                            Task {
                                if emas3.activeAuthMode == .ephemeralWebView {
                                    try? await emas3.connectWithWebSync()
                                } else {
                                    await emas3.syncIfConnected(force: true)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if emas3.isSyncing {
                                    ProgressView().controlSize(.mini)
                                }
                                Text(isID ? "Sinkron" : "Sync")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(palette.accent))
                        }
                        .buttonStyle(.plain)
                        .disabled(emas3.isSyncing)

                        Button(isID ? "Putuskan" : "Disconnect") {
                            Task {
                                await provider.disconnect(source: .emas3)
                                emasPassword = ""
                                emasSecurityKey = ""
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ThemePalette.danger)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(ThemePalette.danger.opacity(0.14)))
                    }
                } else {
                    HStack(spacing: 4) {
                        modeButton(
                            title: isID ? "Kredensial" : "Credentials",
                            selected: emasAuthMode == .credentials
                        ) { emasAuthMode = .credentials }

                        modeButton(
                            title: "Security Key",
                            selected: emasAuthMode == .securityKey
                        ) { emasAuthMode = .securityKey }

                        modeButton(
                            title: "SSO WebView",
                            selected: emasAuthMode == .webView
                        ) { emasAuthMode = .webView }
                    }

                    switch emasAuthMode {
                    case .credentials:
                        TextField("Username SSO UI", text: $emasUsername)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed))

                        SecureField(isID ? "Kata sandi SSO UI" : "SSO UI Password", text: $emasPassword)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed))
                            .onSubmit { submitEmasCredentials(emas3) }

                        Button {
                            submitEmasCredentials(emas3)
                        } label: {
                            HStack(spacing: 4) {
                                if emas3.isSyncing { ProgressView().controlSize(.mini) }
                                Text(isID ? "Hubungkan EMAS 3" : "Connect EMAS 3")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(palette.accent))
                        }
                        .buttonStyle(.plain)
                        .disabled(emas3.isSyncing || emasUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || emasPassword.isEmpty)

                    case .securityKey:
                        SecureField(
                            isID ? "Tempel Security Key EMAS 3..." : "Paste EMAS 3 Security Key...",
                            text: $emasSecurityKey
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(palette.foreground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.pressed))
                        .onSubmit { submitEmasToken(emas3) }

                        HStack(spacing: 6) {
                            Button {
                                submitEmasToken(emas3)
                            } label: {
                                HStack(spacing: 4) {
                                    if emas3.isSyncing { ProgressView().controlSize(.mini) }
                                    Text(isID ? "Hubungkan Token" : "Connect Token")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(palette.onAccent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(palette.accent))
                            }
                            .buttonStyle(.plain)
                            .disabled(emas3.isSyncing || emasSecurityKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Button {
                                NSWorkspace.shared.open(emas3.securityKeyGuideURL)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.system(size: 10))
                                    Text(isID ? "Buka Security Keys" : "Open Keys")
                                        .font(.system(size: 10.5, weight: .medium))
                                }
                                .foregroundStyle(palette.foreground)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(palette.pressed))
                            }
                            .buttonStyle(.plain)
                        }

                    case .webView:
                        Text(isID
                             ? "Cocok untuk akun CAS SSO UI. WebView sementara langsung dihancurkan setelah sinkron."
                             : "Ideal for CAS SSO UI accounts. Ephemeral WebView is destroyed immediately after sync.")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            Task { try? await emas3.connectWithWebSync() }
                        } label: {
                            HStack(spacing: 4) {
                                if emas3.isSyncing { ProgressView().controlSize(.mini) }
                                Image(systemName: "safari")
                                    .font(.system(size: 10.5))
                                Text(isID ? "Login SSO UI (WebView)" : "Sign In SSO UI (WebView)")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(palette.accent))
                        }
                        .buttonStyle(.plain)
                        .disabled(emas3.isSyncing)
                    }

                    if let err = emas3.lastError {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(err)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(ThemePalette.danger)
                                .fixedSize(horizontal: false, vertical: true)

                            if emas3.lastErrorSuggestsSecurityKey || emas3.lastErrorSuggestsWebSyncFallback {
                                HStack(spacing: 8) {
                                    if emasAuthMode != .securityKey {
                                        Button(isID ? "Pakai Security Key →" : "Use Security Key →") {
                                            emasAuthMode = .securityKey
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(ThemePalette.info)
                                    }
                                    if emasAuthMode != .webView {
                                        Button(isID ? "Coba SSO WebView →" : "Try SSO WebView →") {
                                            emasAuthMode = .webView
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                    }
                                }
                            }
                        }
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(ThemePalette.danger.opacity(0.12)))
                    }
                }
            } else {
                Text(isID ? "Aktifkan toggle untuk MK MPK / lintas fakultas di EMAS 3." : "Enable toggle for MPK / cross-faculty courses on EMAS 3.")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(palette.raised)
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(palette.rim, lineWidth: 0.7))
        )
        .opacity(status.isEnabled ? 1.0 : 0.72)
    }

    private func uiDeadlinesBody(provider: UIAggregatedLMSProvider, isID: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let err = provider.lastError {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 11))
                        .foregroundStyle(ThemePalette.warn)
                    Text(err)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThemePalette.warn.opacity(0.14)))
            }

            if provider.deadlines.isEmpty {
                VStack(spacing: 6) {
                    Spacer(minLength: 8)
                    LumiPixelMascotView(
                        look: viewModel.settings.lumiLook,
                        height: 36,
                        body: true,
                        mood: .allClear,
                        isCalm: viewModel.settings.lumiCalm
                    )
                    Text(isID ? "Tidak ada tenggat aktif saat ini." : "No active deadlines right now.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text(isID ? "\(provider.providerName) terpantau bersih." : "\(provider.providerName) is all caught up.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text2)
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(provider.deadlines) { item in
                            deadlineRow(item, isID: isID)
                        }
                    }
                    .padding(.bottom, 10)
                }
            }

            HStack(spacing: 8) {
                if let syncedAt = provider.lastSyncedAt {
                    Text(isID
                         ? "Sinkron \(syncedAt.formatted(date: .omitted, time: .shortened))"
                         : "Synced \(syncedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                } else {
                    Text(isID ? "Cache offline" : "Offline cache")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                }
                Spacer()
                Text("\(provider.deadlines.filter { !$0.isSubmitted }.count) \(isID ? "aktif" : "open")")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.text2)
            }

            previewDisclosure(isID: isID)
        }
    }

    private func sourceRoleBadge(isPrimary: Bool, isID: Bool) -> some View {
        Text(isPrimary ? (isID ? "Utama" : "Primary") : (isID ? "Opsional" : "Optional"))
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(isPrimary ? palette.onAccent : palette.text2)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(isPrimary ? palette.accent : palette.pressed))
    }

    // MARK: - ITB Aggregated LMS Body (Edunex + MS Teams)

    private func itbBody(provider: ITBAggregatedLMSProvider, isID: Bool) -> some View {
        let showingSources = showITBSources || !provider.isConnected

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                miniCampusBadge(campus: .itb, isID: isID)

                Text(isID ? "Tugas ITB" : "ITB Deadlines")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)

                Spacer(minLength: 4)

                HStack(spacing: 3) {
                    Button(isID ? "Tenggat" : "Deadlines") {
                        showITBSources = false
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: !showingSources ? .semibold : .medium))
                    .foregroundStyle(!showingSources ? palette.onAccent : palette.text2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(!showingSources ? palette.accent : palette.raised))

                    Button(isID ? "Sumber" : "Sources") {
                        showITBSources = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: showingSources ? .semibold : .medium))
                    .foregroundStyle(showingSources ? palette.onAccent : palette.text2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(showingSources ? palette.accent : palette.raised))
                }
            }

            if showingSources {
                VStack(alignment: .leading, spacing: 7) {
                    SecurityTrustBannerView(
                        campus: .itb,
                        palette: palette,
                        language: viewModel.settings.language
                    )
                    ITBConnectionView(
                        provider: provider,
                        palette: palette,
                        language: viewModel.settings.language
                    )
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if let err = provider.lastError {
                        HStack(spacing: 6) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.system(size: 11))
                                .foregroundStyle(ThemePalette.warn)
                            Text(err)
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.text2)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThemePalette.warn.opacity(0.14)))
                    }

                    if provider.deadlines.isEmpty {
                        VStack(spacing: 6) {
                            Spacer(minLength: 8)
                            LumiPixelMascotView(
                                look: viewModel.settings.lumiLook,
                                height: 36,
                                body: true,
                                mood: .allClear,
                                isCalm: viewModel.settings.lumiCalm
                            )
                            Text(isID ? "Tidak ada tenggat aktif saat ini." : "No active deadlines right now.")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.foreground)
                            Text(isID ? "Edunex & MS Teams terpantau bersih." : "Edunex & MS Teams are all caught up.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.text2)
                            Spacer(minLength: 8)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: 5) {
                                ForEach(provider.deadlines) { item in
                                    deadlineRow(item, isID: isID)
                                }
                            }
                            .padding(.bottom, 10)
                        }
                    }

                    HStack(spacing: 8) {
                        if let syncedAt = provider.lastSyncedAt {
                            Text(isID
                                 ? "Sinkron \(syncedAt.formatted(date: .omitted, time: .shortened))"
                                 : "Synced \(syncedAt.formatted(date: .omitted, time: .shortened))")
                                .font(.system(size: 10))
                                .foregroundStyle(palette.text3)
                        } else {
                            Text(isID ? "Cache offline" : "Offline cache")
                                .font(.system(size: 10))
                                .foregroundStyle(palette.text3)
                        }
                        Spacer()
                        Text("\(provider.deadlines.filter { !$0.isSubmitted }.count) \(isID ? "aktif" : "open")")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.text2)
                    }
                }
            }

            previewDisclosure(isID: isID)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Header (UGM eLOK Moodle)

    private func headerRow(provider: MoodleLMSProvider, campus: CampusProfile, isID: Bool) -> some View {
        HStack(spacing: 7) {
            miniCampusBadge(campus: campus, isID: isID)

            Text(campus.lmsName)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(palette.foreground)

            genericStatusPill(state: provider.connectionState, isID: isID)

            Spacer(minLength: 4)

            if provider.isConnected {
                Button {
                    Task { await provider.syncIfConnected(force: true) }
                } label: {
                    if provider.isSyncing {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 22, height: 22)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(palette.raised))
                    }
                }
                .buttonStyle(.plain)
                .disabled(provider.isSyncing)
                .help(isID ? "Sinkronkan sekarang" : "Refresh deadlines")

                Button {
                    Task {
                        await provider.disconnect()
                        password = ""
                        securityKey = ""
                    }
                } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ThemePalette.danger)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(ThemePalette.danger.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .help(isID ? "Putuskan akun & hapus token Keychain" : "Disconnect & remove Keychain token")
            }
        }
    }

    private func genericStatusPill(state: CampusConnectionState, isID: Bool) -> some View {
        let (dotColor, label): (Color, String) = {
            switch state {
            case .connected(let account):
                return (ThemePalette.charge, account)
            case .connecting:
                return (ThemePalette.warn, isID ? "Menghubungkan..." : "Connecting...")
            case .error:
                return (ThemePalette.danger, isID ? "Perlu masuk ulang" : "Reconnect")
            case .disconnected:
                return (palette.text3, isID ? "Belum terhubung" : "Not connected")
            }
        }()

        return HStack(spacing: 4) {
            Circle()
                .fill(dotColor)
                .frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(Capsule().fill(palette.pressed))
    }

    // MARK: - Disconnected Login Form (UGM eLOK)

    private func disconnectedBody(provider: MoodleLMSProvider, campus: CampusProfile, isID: Bool) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    modeButton(
                        title: isID ? "Login Kredensial" : "Credentials",
                        selected: authMode == .credentials
                    ) { authMode = .credentials }

                    modeButton(
                        title: isID ? "Security Key / Token" : "Security Key / Token",
                        selected: authMode == .securityKey
                    ) { authMode = .securityKey }
                }

                if authMode == .credentials {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField(
                            campus == .ui ? "Username SSO UI" : "Username UGM ID",
                            text: $username
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))

                        SecureField(isID ? "Kata sandi" : "Password", text: $password)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                            .onSubmit { submitCredentials(provider: provider) }

                        HStack(spacing: 8) {
                            Button {
                                submitCredentials(provider: provider)
                            } label: {
                                HStack(spacing: 5) {
                                    if provider.isSyncing {
                                        ProgressView().controlSize(.mini)
                                    }
                                    Text(isID ? "Hubungkan \(campus.lmsName)" : "Connect \(campus.lmsName)")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundStyle(palette.onAccent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(palette.accent))
                            }
                            .buttonStyle(.plain)
                            .disabled(provider.isSyncing || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)

                            Text(isID ? "Token disimpan di Keychain macOS" : "Token stored in macOS Keychain")
                                .font(.system(size: 10))
                                .foregroundStyle(palette.text3)
                                .lineLimit(1)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        SecureField(
                            isID ? "Tempel Moodle Security Key..." : "Paste Moodle Security Key...",
                            text: $securityKey
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(palette.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                        .onSubmit { submitToken(provider: provider) }

                        Text(isID
                             ? "Buka Profil → Preferences → Security keys → salin token 'Moodle mobile web service'."
                             : "Open Profile → Preferences → Security keys → copy 'Moodle mobile web service' token.")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.text3)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 6) {
                            Button {
                                submitToken(provider: provider)
                            } label: {
                                HStack(spacing: 5) {
                                    if provider.isSyncing {
                                        ProgressView().controlSize(.mini)
                                    }
                                    Text(isID ? "Hubungkan Token" : "Connect Token")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundStyle(palette.onAccent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(palette.accent))
                            }
                            .buttonStyle(.plain)
                            .disabled(provider.isSyncing || securityKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Button {
                                NSWorkspace.shared.open(provider.securityKeyGuideURL)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.system(size: 10.5))
                                    Text(isID ? "Buka Security Keys" : "Open Security Keys")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(palette.foreground)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5.5)
                                .background(Capsule().fill(palette.raised))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let err = provider.lastError {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(err)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(ThemePalette.danger)
                            .fixedSize(horizontal: false, vertical: true)

                        if provider.lastErrorSuggestsSecurityKey && authMode != .securityKey {
                            Button(isID ? "Gunakan Security Key saja →" : "Switch to Security Key →") {
                                authMode = .securityKey
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(ThemePalette.info)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(ThemePalette.danger.opacity(0.12))
                    )
                }

                SecurityTrustBannerView(
                    campus: campus,
                    palette: palette,
                    language: viewModel.settings.language
                )

                previewDisclosure(isID: isID)
            }
            .padding(.bottom, 14)
        }
    }

    // MARK: - Connected Deadlines List (UGM eLOK)

    private func connectedBody(provider: MoodleLMSProvider, isID: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let err = provider.lastError {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 11))
                        .foregroundStyle(ThemePalette.warn)
                    Text(err)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThemePalette.warn.opacity(0.14)))
            }

            if provider.deadlines.isEmpty {
                VStack(spacing: 6) {
                    Spacer(minLength: 8)
                    LumiPixelMascotView(
                        look: viewModel.settings.lumiLook,
                        height: 36,
                        body: true,
                        mood: .allClear,
                        isCalm: viewModel.settings.lumiCalm
                    )
                    Text(isID ? "Tidak ada tenggat aktif saat ini." : "No active deadlines right now.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text(isID ? "Semua tugas terpantau bersih." : "You are all caught up.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text2)
                    Spacer(minLength: 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(provider.deadlines) { item in
                            deadlineRow(item, isID: isID)
                        }
                    }
                    .padding(.bottom, 10)
                }
            }

            HStack(spacing: 8) {
                if let syncedAt = provider.lastSyncedAt {
                    Text(isID
                         ? "Sinkron \(syncedAt.formatted(date: .omitted, time: .shortened))"
                         : "Synced \(syncedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                } else {
                    Text(isID ? "Cache offline" : "Offline cache")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                }
                Spacer()
                Text("\(provider.deadlines.filter { !$0.isSubmitted }.count) \(isID ? "aktif" : "open")")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.text2)
            }
        }
    }

    private func deadlineRow(_ item: AcademicDeadline, isID: Bool) -> some View {
        let now = viewModel.currentMinuteDate
        let tier = item.urgencyTier(now: now)
        let accent: Color = {
            if item.isSubmitted { return ThemePalette.charge }
            switch tier {
            case .overdue, .due1h, .due3h: return ThemePalette.danger
            case .due6h, .due12h, .due24h: return ThemePalette.warn
            default: return ThemePalette.info
            }
        }()

        let statusText: String = {
            switch item.submissionStatus {
            case .draft: return isID ? "Draf" : "Draft"
            case .notSubmitted: return isID ? "Belum" : "Open"
            case .submitted: return isID ? "Terkumpul" : "Submitted"
            case .graded: return isID ? "Dinilai" : "Graded"
            }
        }()

        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(accent)
                .frame(width: 3, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(item.isSubmitted ? palette.text2 : palette.foreground)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if item.campus == .ui {
                        Text(item.resolvedSourceName)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(palette.text2)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(palette.pressed))
                    }
                    let courseLabel = item.courseCode.isEmpty ? item.courseName : item.courseCode
                    if !courseLabel.isEmpty {
                        Text(courseLabel)
                            .lineLimit(1)
                        Text("·")
                    }
                    Text(relativeDueText(dueDate: item.dueDate, now: now, isID: isID))
                        .foregroundStyle(item.isSubmitted ? palette.text3 : accent)
                        .fontWeight(.medium)
                }
                .font(.system(size: 10))
                .foregroundStyle(palette.text3)
            }

            Spacer(minLength: 4)

            Text(statusText)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(item.submissionStatus == .draft ? ThemePalette.warn : (item.isSubmitted ? ThemePalette.charge : palette.text2))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule().fill(
                        item.submissionStatus == .draft
                            ? ThemePalette.warn.opacity(0.16)
                            : (item.isSubmitted ? ThemePalette.charge.opacity(0.15) : palette.pressed)
                    )
                )

            if let url = item.sourceURL {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.text2)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(isID ? "Buka tugas di browser" : "Open assignment in browser")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.raised)
        )
    }

    // MARK: - Helpers

    private func modeButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.foreground : palette.text2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(selected ? palette.pressed : palette.raised))
        }
        .buttonStyle(.plain)
    }

    private func previewDisclosure(isID: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { showMascotPreviewStrip.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showMascotPreviewStrip ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(isID ? "Simulasi Animasi Maskot Deadline" : "Deadline Mascot Simulation")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(palette.text3)
            }
            .buttonStyle(.plain)

            if showMascotPreviewStrip {
                HStack(spacing: 4) {
                    ForEach(Self.quickTiers) { tier in
                        let active = previewTier == tier
                        Button(tier.displayName(language: viewModel.settings.language)) {
                            previewTier = tier
                            viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 9.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? palette.onAccent : palette.foreground)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(active ? palette.accent : palette.raised))
                    }
                    Spacer()
                    Button(isID ? "Test" : "Test") {
                        viewModel.soundPlayer.play(.chirp, settings: viewModel.settings)
                        viewModel.simulateDeadlineAlert(previewTier, showInNotch: true)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(palette.accent))
                }
            }
        }
        .padding(.top, 2)
    }

    private func submitSceleCredentials(_ scele: SceleUIProvider) {
        let user = sceleUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = scelePassword
        guard !user.isEmpty, !pass.isEmpty else { return }
        Task {
            do {
                try await scele.connectWithCredentials(username: user, password: pass)
                scelePassword = ""
            } catch {}
        }
    }

    private func submitSceleToken(_ scele: SceleUIProvider) {
        let key = sceleSecurityKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        Task {
            do {
                try await scele.connectWithToken(key)
                sceleSecurityKey = ""
            } catch {}
        }
    }

    private func submitEmasCredentials(_ emas3: Emas3UIProvider) {
        let user = emasUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = emasPassword
        guard !user.isEmpty, !pass.isEmpty else { return }
        Task {
            do {
                try await emas3.connectWithCredentials(username: user, password: pass)
                emasPassword = ""
            } catch {}
        }
    }

    private func submitEmasToken(_ emas3: Emas3UIProvider) {
        let key = emasSecurityKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        Task {
            do {
                try await emas3.connectWithToken(key)
                emasSecurityKey = ""
            } catch {}
        }
    }

    private func submitCredentials(provider: MoodleLMSProvider) {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = password
        guard !user.isEmpty, !pass.isEmpty else { return }
        Task {
            do {
                try await provider.connectWithCredentials(username: user, password: pass)
                password = ""
            } catch {
                // Error is reflected directly on provider.lastError
            }
        }
    }

    private func submitToken(provider: MoodleLMSProvider) {
        let key = securityKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        Task {
            do {
                try await provider.connectWithToken(key)
                securityKey = ""
            } catch {
                // Error is reflected directly on provider.lastError
            }
        }
    }

    private func relativeDueText(dueDate: Date, now: Date, isID: Bool) -> String {
        let delta = dueDate.timeIntervalSince(now)
        if delta <= 0 {
            let mins = max(1, Int((-delta) / 60))
            if mins < 60 { return isID ? "Lewat \(mins)m" : "Overdue \(mins)m" }
            let hrs = mins / 60
            return isID ? "Lewat \(hrs)j" : "Overdue \(hrs)h"
        }
        let mins = Int(delta / 60)
        if mins < 60 { return isID ? "\(mins)m lagi" : "\(mins)m left" }
        let hrs = mins / 60
        if hrs < 24 {
            let remMin = mins % 60
            return remMin > 0
                ? (isID ? "\(hrs)j \(remMin)m lagi" : "\(hrs)h \(remMin)m left")
                : (isID ? "\(hrs)j lagi" : "\(hrs)h left")
        }
        let days = hrs / 24
        return isID ? "\(days) hari lagi" : "in \(days)d"
    }
}
