import LumiLiteCore
import SwiftUI

/// "Make your account" step (Lumi: "Pick a username so friends can find you. (3–20 letters, numbers or _)").
/// Shown as a gate right after sign-in when `profiles.username` is empty, and reused to edit the profile later.
struct ProfileSetupView: View {
    @Bindable var coordinator: SocialCoordinator
    let palette: ThemePalette
    let isID: Bool
    let isEditing: Bool
    var onDone: (() -> Void)? = nil

    @State private var username: String = ""
    @State private var displayName: String = ""

    private var localProblem: String? {
        username.isEmpty ? nil : SocialCoordinator.usernameProblem(username)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                Text(isEditing
                     ? (isID ? "Edit profil" : "Edit profile")
                     : (isID ? "Buat akunmu" : "Make your account"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.foreground)

                Text(isID
                     ? "Pilih username supaya teman bisa menemukanmu. (3–20 huruf, angka, atau _)"
                     : "Pick a username so friends can find you. (3–20 letters, numbers or _)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)

                field(prefix: "@", placeholder: "username", text: $username)
                    .onSubmit(save)
                field(prefix: nil, placeholder: isID ? "Nama tampilan (opsional)" : "Display name (optional)", text: $displayName)
                    .onSubmit(save)

                if let problem = localProblem ?? coordinator.profileError {
                    Text(problem)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(ThemePalette.danger)
                }

                HStack(spacing: 6) {
                    Button(action: save) {
                        HStack(spacing: 5) {
                            if coordinator.isSavingProfile {
                                ProgressView().controlSize(.mini)
                            }
                            Text(isID ? "Simpan" : "Save")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(palette.accent))
                    }
                    .buttonStyle(.plain)
                    .disabled(coordinator.isSavingProfile || SocialCoordinator.usernameProblem(username) != nil)

                    if isEditing {
                        Button(isID ? "Batal" : "Cancel") { onDone?() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.text2)
                    } else {
                        Spacer(minLength: 4)
                        Button(isID ? "Keluar" : "Sign out") {
                            Task { await coordinator.signOut() }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.text3)
                    }
                }
            }
            .padding(.bottom, 10)
        }
        .onAppear {
            if let profile = coordinator.currentProfile {
                username = profile.username
                displayName = profile.displayName
            }
        }
    }

    private func field(prefix: String?, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 2) {
            if let prefix {
                Text(prefix)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text3)
            }
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(palette.foreground)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
    }

    private func save() {
        guard SocialCoordinator.usernameProblem(username) == nil, !coordinator.isSavingProfile else { return }
        let name = username
        let display = displayName
        Task {
            if await coordinator.saveProfile(username: name, displayName: display) {
                onDone?()
            }
        }
    }
}
