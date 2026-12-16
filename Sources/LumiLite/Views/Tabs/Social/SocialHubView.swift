import LumiLiteCore
import SwiftUI

public enum SocialSubTab: String, CaseIterable, Identifiable {
    case friends
    case ranks
    case groups
    case stats

    public var id: String { rawValue }

    public func title(isID: Bool) -> String {
        switch self {
        case .friends: return isID ? "Teman" : "Friends"
        case .ranks: return isID ? "Peringkat" : "Ranks"
        case .groups: return isID ? "Grup" : "Groups"
        case .stats: return isID ? "Statistik" : "Stats"
        }
    }
}

private enum SocialEmailAuthMode: String, CaseIterable, Identifiable {
    case signIn
    case signUp
    var id: String { rawValue }
}

/// Standalone Social & Study Stats container view aligned with `ThemePalette`.
/// Accepts `SocialCoordinator` via dependency injection; always allows local `Stats` access without login.
public struct SocialHubView: View {
    @Bindable var coordinator: SocialCoordinator
    let palette: ThemePalette
    let language: AppLanguage

    @State private var activeTab: SocialSubTab = .stats
    @State private var authMode: SocialEmailAuthMode = .signIn
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var newGroupName: String = ""
    @State private var joinCode: String = ""
    @State private var isEditingProfile: Bool = false

    public init(
        coordinator: SocialCoordinator,
        palette: ThemePalette,
        language: AppLanguage = .en,
        initialTab: SocialSubTab? = nil
    ) {
        self.coordinator = coordinator
        self.palette = palette
        self.language = language
        let resolvedInitial = initialTab ?? (coordinator.isSignedIn ? .friends : .stats)
        self._activeTab = State(initialValue: resolvedInitial)
    }

    private var isID: Bool { language == .id }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar
            subTabBar

            if coordinator.isSignedIn, let err = coordinator.errorMessage {
                dismissibleBanner(text: err, tint: ThemePalette.danger) {
                    coordinator.clearNotice()
                }
            } else if coordinator.isSignedIn, let info = coordinator.statusMessage {
                dismissibleBanner(text: info, tint: ThemePalette.info) {
                    coordinator.clearNotice()
                }
            }

            Group {
                if coordinator.isSignedIn && activeTab != .stats
                    && (coordinator.needsProfileSetup || isEditingProfile) {
                    ProfileSetupView(
                        coordinator: coordinator,
                        palette: palette,
                        isID: isID,
                        isEditing: !coordinator.needsProfileSetup,
                        onDone: { isEditingProfile = false }
                    )
                } else {
                switch activeTab {
                case .stats:
                    StudyStatsView(
                        coordinator: coordinator,
                        palette: palette,
                        language: language
                    )
                case .friends:
                    if coordinator.isSignedIn {
                        FriendsTabView(
                            coordinator: coordinator,
                            palette: palette,
                            language: language
                        )
                    } else {
                        authGateView
                    }
                case .ranks:
                    if coordinator.isSignedIn {
                        LeaderboardTabView(
                            coordinator: coordinator,
                            palette: palette,
                            language: language
                        )
                    } else {
                        authGateView
                    }
                case .groups:
                    if coordinator.isSignedIn {
                        groupsSubView
                    } else {
                        authGateView
                    }
                }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear {
            password = ""
        }
    }

    // MARK: - Header & Sub-Tab Bar

    private var headerBar: some View {
        HStack(spacing: 7) {
            Text(isID ? "Sosial & Belajar" : "Social & Study")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(palette.foreground)

            connectionPill

            if case .signedIn(_, let signedEmail) = coordinator.accountMode,
               let handle = coordinator.currentProfile?.username ?? signedEmail,
               !handle.isEmpty {
                Button {
                    if !coordinator.needsProfileSetup {
                        if activeTab == .stats { activeTab = .friends }
                        isEditingProfile.toggle()
                    }
                } label: {
                    Text(handle.hasPrefix("@") ? handle : (coordinator.currentProfile != nil ? "@\(handle)" : handle))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help(isID ? "Edit profil" : "Edit profile")
            }

            Spacer(minLength: 4)

            if coordinator.isSignedIn {
                Button {
                    Task { await coordinator.refreshAll() }
                } label: {
                    if coordinator.isBusy {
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
                .disabled(coordinator.isBusy)
                .help(isID ? "Muat ulang data sosial" : "Refresh social data")

                Button {
                    Task { await coordinator.signOut() }
                } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ThemePalette.danger)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(ThemePalette.danger.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .help(isID ? "Keluar akun sosial" : "Sign out of SeeLumi Social")
            }
        }
    }

    private var connectionPill: some View {
        let (dotColor, label): (Color, String) = {
            switch coordinator.accountMode {
            case .signedIn:
                switch coordinator.realtimeClient.connectionState {
                case .connected:
                    return (ThemePalette.charge, "Live")
                case .connecting:
                    return (ThemePalette.warn, isID ? "Menyambung..." : "Connecting")
                case .reconnecting:
                    return (ThemePalette.warn, isID ? "Menyambung ulang..." : "Reconnecting")
                case .pausedForSleep:
                    return (palette.text3, isID ? "Jeda" : "Paused")
                case .disconnected:
                    return (palette.text3, isID ? "Terputus" : "Disconnected")
                case .error:
                    return (ThemePalette.danger, isID ? "Galat" : "Error")
                }
            case .localStudyOnly:
                return (ThemePalette.warn, isID ? "Lokal saja" : "Local only")
            case .signedOut:
                return (palette.text3, isID ? "Offline / Lokal" : "Local stats")
            }
        }()

        return HStack(spacing: 4) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(palette.raised))
    }

    private var subTabBar: some View {
        HStack(spacing: 4) {
            ForEach(SocialSubTab.allCases) { tab in
                let selected = activeTab == tab
                Button {
                    activeTab = tab
                } label: {
                    Text(tab.title(isID: isID))
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? palette.onAccent : palette.text2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(selected ? palette.accent : palette.raised))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Auth Gate (Email/Password + Google PKCE + Local Only Fallback)

    private var authGateView: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                if case .localStudyOnly(let reason) = coordinator.accountMode {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(ThemePalette.warn)
                        Text(reason)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(ThemePalette.warn.opacity(0.14))
                    )
                }

                HStack(spacing: 4) {
                    authModeButton(title: isID ? "Masuk" : "Sign In", selected: authMode == .signIn) {
                        authMode = .signIn
                    }
                    authModeButton(title: isID ? "Daftar" : "Sign Up", selected: authMode == .signUp) {
                        authMode = .signUp
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    TextField(isID ? "Email kampus atau pribadi" : "Campus or personal email", text: $email)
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
                        .onSubmit { submitEmailAuth() }

                    HStack(spacing: 6) {
                        Button {
                            submitEmailAuth()
                        } label: {
                            HStack(spacing: 5) {
                                if coordinator.isBusy {
                                    ProgressView().controlSize(.mini)
                                }
                                Text(authMode == .signIn
                                     ? (isID ? "Masuk Email" : "Sign In")
                                     : (isID ? "Buat Akun" : "Create Account"))
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(palette.accent))
                        }
                        .buttonStyle(.plain)
                        .disabled(coordinator.isBusy || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)

                        Button {
                            Task { await coordinator.signInWithGoogle() }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "globe")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(coordinator.googleRetryableError != nil
                                     ? (isID ? "Coba lagi" : "Retry")
                                     : (isID ? "Lanjut dengan Google" : "Continue with Google"))
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(palette.raised)
                                    .overlay(Capsule().stroke(palette.rim, lineWidth: 1))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(coordinator.isBusy)
                    }
                }

                if coordinator.isAwaitingGoogle {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(isID
                             ? "Selesaikan login Google di browser (maks. 5 menit)..."
                             : "Finish Google sign-in in your browser (up to 5 min)...")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.text2)
                        Spacer(minLength: 4)
                        Button(isID ? "Batal" : "Cancel") {
                            coordinator.cancelGoogleSignIn()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ThemePalette.danger)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                }

                if let err = coordinator.errorMessage {
                    Text(err)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(ThemePalette.danger)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThemePalette.danger.opacity(0.12)))
                }

                if let info = coordinator.statusMessage {
                    Text(info)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(ThemePalette.info)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThemePalette.info.opacity(0.12)))
                }

                HStack(spacing: 6) {
                    Text(isID
                         ? "Statistik belajar lokal tetap jalan 100% offline tanpa login."
                         : "Local study tracking works 100% offline without signing in.")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                    Spacer(minLength: 4)
                    Button(isID ? "Buka Statistik →" : "Open Stats →") {
                        activeTab = .stats
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.legibleAccent)
                }
            }
            .padding(.bottom, 10)
        }
    }

    // MARK: - Groups Sub-Tab

    private var groupsSubView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField(isID ? "Nama grup baru..." : "New study group...", text: $newGroupName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                    .onSubmit { createGroupAction() }

                Button(isID ? "Buat" : "Create") {
                    createGroupAction()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(Capsule().fill(palette.accent))
                .disabled(newGroupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 6) {
                TextField(isID ? "Kode undangan grup..." : "Group invite code...", text: $joinCode)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                    .onSubmit { joinGroupAction() }

                Button(isID ? "Gabung" : "Join") {
                    joinGroupAction()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(Capsule().fill(palette.pressed))
                .disabled(joinCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if coordinator.groups.isEmpty {
                VStack(spacing: 4) {
                    Spacer(minLength: 10)
                    Text(isID ? "Belum ada grup belajar" : "No study groups yet")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.text2)
                    Text(isID ? "Buat grup atau masukkan kode undangan." : "Create a group or join with an invite code.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text3)
                    Spacer(minLength: 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(coordinator.groups) { group in
                            HStack(spacing: 8) {
                                Text(group.emoji ?? "📚")
                                    .font(.system(size: 14))
                                    .frame(width: 26, height: 26)
                                    .background(Circle().fill(palette.pressed))

                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(group.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(palette.foreground)
                                        .lineLimit(1)
                                    Text("\(group.memberIds.count) \(isID ? "anggota" : "members")")
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.text3)
                                }

                                Spacer()

                                if let code = group.inviteCode, !code.isEmpty {
                                    Text(code)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(palette.text2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(palette.pressed))
                                }

                                Button(isID ? "Peringkat" : "Ranks") {
                                    activeTab = .ranks
                                    Task {
                                        await coordinator.refreshLeaderboard(
                                            window: coordinator.selectedLeaderboardWindow,
                                            groupId: group.id
                                        )
                                    }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.legibleAccent)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }

    // MARK: - Helpers

    private func dismissibleBanner(text: String, tint: Color, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(tint)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(tint)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.12)))
    }

    private func authModeButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.foreground : palette.text2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Capsule().fill(selected ? palette.pressed : palette.raised))
        }
        .buttonStyle(.plain)
    }

    private func submitEmailAuth() {
        let addr = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let pwd = password
        guard !addr.isEmpty, !pwd.isEmpty else { return }
        Task {
            switch authMode {
            case .signIn:
                await coordinator.signInWithEmail(email: addr, password: pwd)
            case .signUp:
                await coordinator.signUpWithEmail(email: addr, password: pwd)
            }
            if coordinator.isSignedIn {
                password = ""
            }
        }
    }

    private func createGroupAction() {
        let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        newGroupName = ""
        Task { await coordinator.createGroup(name: name) }
    }

    private func joinGroupAction() {
        let code = joinCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        joinCode = ""
        Task { await coordinator.joinGroup(inviteCode: code) }
    }
}
