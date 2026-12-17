import LumiLiteCore
import SwiftUI

/// Live availability line under the username field (`checking` / `available` / `already taken` / invalid).
struct UsernameAvailabilityLine: View {
    let state: UsernameAvailability
    let palette: ThemePalette
    let isID: Bool

    var body: some View {
        let (text, color, icon): (String, Color, String?) = {
            switch state {
            case .idle: return ("", palette.text3, nil)
            case .invalid(let m): return (m, palette.dangerColor, "exclamationmark.circle")
            case .checking: return (isID ? "Mengecek…" : "Checking…", palette.text3, nil)
            case .available: return (isID ? "Tersedia" : "Available", palette.chargeColor, "checkmark.circle.fill")
            case .taken: return (isID ? "Sudah dipakai" : "Already taken", palette.dangerColor, "xmark.circle.fill")
            case .unchanged: return (isID ? "Username kamu sekarang" : "Your current username", palette.text3, nil)
            case .failed(let m): return (m, palette.warnColor, "wifi.exclamationmark")
            }
        }()
        HStack(spacing: 4) {
            if state == .checking { ProgressView().controlSize(.mini) }
            if let icon { Image(systemName: icon).font(.system(size: 10)) }
            Text(text).font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(color)
        .frame(height: text.isEmpty ? 0 : 14)
    }
}

/// "Make your account" (Lumi: "Pick a username so friends can find you. (3–20 letters, numbers or _)").
/// Gate right after sign-in when `profiles.username` is empty; Profile reuses the same live check for edits.
struct ProfileSetupView: View {
    let people: PeopleCoordinator
    let palette: ThemePalette
    let isID: Bool
    let isEditing: Bool
    var onDone: (() -> Void)? = nil

    @State private var username = ""
    @State private var displayName = ""
    @State private var checker: UsernameAvailabilityChecker?

    private var social: SocialCoordinator { people.social }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                Text(isID ? "Buat akunmu" : "Make your account")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(palette.foreground)
                Text(isID ? "Pilih username supaya teman bisa menemukanmu. (3–20 huruf, angka, atau _)"
                          : "Pick a username so friends can find you. (3–20 letters, numbers or _)")
                    .font(.system(size: 10.5)).foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                PeopleField(palette: palette, prefix: "@", placeholder: "username", text: $username, onSubmit: save)
                    .onChange(of: username) { _, v in checker?.update(v, currentUsername: social.currentProfile?.username) }
                if let checker { UsernameAvailabilityLine(state: checker.state, palette: palette, isID: isID) }
                PeopleField(palette: palette, placeholder: isID ? "Nama tampilan (opsional)" : "Display name (optional)", text: $displayName, onSubmit: save)
                if let err = social.profileError {
                    Text(err).font(.system(size: 10.5, weight: .medium)).foregroundStyle(palette.dangerColor)
                }
                HStack {
                    PeopleButton(palette: palette, title: isID ? "Buat profil" : "Create profile", kind: .primary,
                                 busy: social.isSavingProfile, disabled: !(checker?.state.allowsSave ?? false), action: save)
                    Spacer()
                    Button(isID ? "Keluar" : "Sign out") { Task { await people.signOut() } }
                        .buttonStyle(.plain).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(palette.dangerColor)
                }
            }
            .padding(.bottom, 10)
        }
        .onAppear {
            if checker == nil { checker = people.usernameChecker() }
            if username.isEmpty, let p = social.currentProfile {
                username = p.username
                displayName = p.displayName
            }
        }
        .onDisappear { checker?.cancel() }
    }

    private func save() {
        guard checker?.state.allowsSave ?? false else { return }
        let u = username, d = displayName
        Task {
            // Final server-side validation still applies (409 / 23505 → "already taken").
            if await social.saveProfile(username: u, displayName: d) { onDone?() }
        }
    }
}
