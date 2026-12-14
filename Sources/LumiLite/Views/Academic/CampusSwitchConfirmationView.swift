import LumiLiteCore
import SwiftUI

/// Standalone 2-step confirmation view ("Konfirmasi 2 Kali") for switching Campus (UI / UGM / ITB)
/// or UI Faculty (Fasilkom / Non-Fasilkom) from Settings.
/// Prevents accidental profile switches by enforcing Step 1 (impact review + Keychain option)
/// before Step 2 (explicit final confirmation) via `CampusSwitchConfirmationStateMachine`.
public struct CampusSwitchConfirmationView: View {
    @Bindable private var stateMachine: CampusSwitchConfirmationStateMachine
    private let palette: ThemePalette
    private let language: AppLanguage
    private let onConfirm: (CampusSwitchDecision) -> Void
    private let onCancel: () -> Void

    public init(
        stateMachine: CampusSwitchConfirmationStateMachine,
        palette: ThemePalette,
        language: AppLanguage = .id,
        onConfirm: @escaping (CampusSwitchDecision) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.stateMachine = stateMachine
        self.palette = palette
        self.language = language
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    public init(
        currentProfile: AcademicProfileSelection,
        targetProfile: AcademicProfileSelection,
        palette: ThemePalette,
        language: AppLanguage = .id,
        onConfirm: @escaping (CampusSwitchDecision) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.stateMachine = CampusSwitchConfirmationStateMachine(
            currentProfile: currentProfile,
            targetProfile: targetProfile
        )
        self.palette = palette
        self.language = language
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    public var body: some View {
        let isID = language == .id

        VStack(alignment: .leading, spacing: 10) {
            headerRow(isID: isID)

            switch stateMachine.step {
            case .reviewImpact:
                stepOneBody(isID: isID)
            case .finalConfirmation:
                stepTwoBody(isID: isID)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(palette.raised)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(palette.rim, lineWidth: 0.8)
                )
        )
    }

    // MARK: - Header & Step Indicator

    private func headerRow(isID: Bool) -> some View {
        let heading: String = {
            if stateMachine.isFacultyOnlySwitch {
                return isID ? "Ganti Fakultas UI" : "Switch UI Faculty"
            }
            return isID ? "Ganti Profil Kampus" : "Switch Campus Profile"
        }()

        let stepText: String = {
            switch stateMachine.step {
            case .reviewImpact:
                return isID ? "Langkah 1 dari 2" : "Step 1 of 2"
            case .finalConfirmation:
                return isID ? "Langkah 2 dari 2" : "Step 2 of 2"
            }
        }()

        return HStack(spacing: 8) {
            Image(systemName: stateMachine.step == .reviewImpact ? "arrow.left.arrow.right.circle.fill" : "exclamationmark.shield.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(stateMachine.step == .reviewImpact ? palette.accent : ThemePalette.warn)

            VStack(alignment: .leading, spacing: 1) {
                Text(heading)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.foreground)
                Text(stateMachine.step == .reviewImpact
                     ? (isID ? "Tinjau perubahan profil sebelum melanjutkan." : "Review profile changes before continuing.")
                     : (isID ? "Konfirmasi final untuk mencegah salah pencet." : "Final confirmation to prevent accidental switches."))
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(stepText)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(stateMachine.step == .reviewImpact ? palette.foreground : palette.onAccent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill(
                        stateMachine.step == .reviewImpact ? palette.pressed : ThemePalette.warn
                    )
                )
        }
    }

    // MARK: - Step 1: Impact Review

    private func stepOneBody(isID: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                profileCard(
                    label: isID ? "Saat Ini" : "Current",
                    selection: stateMachine.currentProfile,
                    isTarget: false
                )

                Image(systemName: "arrow.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.text3)

                profileCard(
                    label: isID ? "Tujuan" : "Target",
                    selection: stateMachine.targetProfile,
                    isTarget: true
                )
            }

            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(ThemePalette.warn)
                    .padding(.top, 1)

                Text(isID
                     ? "Tampilan jadwal kuliah dan daftar tugas dari kampus atau fakultas sebelumnya akan direset agar sesuai dengan profil tujuan."
                     : "The active class schedule and assignment list from your previous campus or faculty will be reset to match the target profile.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ThemePalette.warn.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(ThemePalette.warn.opacity(0.32), lineWidth: 0.7)
                    )
            )

            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $stateMachine.clearPreviousKeychainCredentials) {
                    Text(isID
                         ? "Hapus juga token/sesi sebelumnya dari macOS Keychain"
                         : "Also remove previous tokens/sessions from macOS Keychain")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.foreground)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)

                Text(stateMachine.clearPreviousKeychainCredentials
                     ? (isID
                        ? "Token lama akan dihapus permanen dari Keychain perangkat ini."
                        : "Previous tokens will be permanently deleted from this Mac's Keychain.")
                     : (isID
                        ? "Token lama tetap tersimpan aman di Keychain jika kamu ingin kembali lagi."
                        : "Previous tokens stay safely in Keychain if you decide to switch back later."))
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.text3)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.pressed)
            )

            HStack(spacing: 8) {
                Button(isID ? "Batal" : "Cancel") {
                    stateMachine.cancel()
                    onCancel()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.text2)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(palette.pressed))

                Spacer(minLength: 4)

                Button {
                    stateMachine.proceedToStepTwo()
                } label: {
                    HStack(spacing: 4) {
                        Text(isID ? "Lanjut Konfirmasi" : "Continue to Confirm")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(palette.accent))
                }
                .buttonStyle(.plain)
                .disabled(!stateMachine.canAdvanceToStepTwo)
                .opacity(stateMachine.canAdvanceToStepTwo ? 1.0 : 0.45)
            }
        }
    }

    // MARK: - Step 2: Final Explicit Confirmation

    private func stepTwoBody(isID: Bool) -> some View {
        let keychainColor = stateMachine.clearPreviousKeychainCredentials ? ThemePalette.danger : ThemePalette.info

        return VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    CampusLogoView(campusID: stateMachine.currentProfile.campus.logoID, size: 20)
                    Text(stateMachine.currentProfile.title(language: language))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.text2)

                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.text3)

                    CampusLogoView(campusID: stateMachine.targetProfile.campus.logoID, size: 20)
                    Text(stateMachine.targetProfile.title(language: language))
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(palette.foreground)
                }

                Text(isID
                     ? "Apakah kamu yakin ingin berpindah ke \(stateMachine.targetProfile.title(language: language)) (\(stateMachine.targetProfile.subtitle(language: language)))?"
                     : "Are you sure you want to switch to \(stateMachine.targetProfile.title(language: language)) (\(stateMachine.targetProfile.subtitle(language: language)))?")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.foreground)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Image(systemName: stateMachine.clearPreviousKeychainCredentials ? "key.slash.fill" : "key.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(keychainColor)
                    Text(stateMachine.clearPreviousKeychainCredentials
                         ? (isID ? "Token & sesi sebelumnya di macOS Keychain akan dihapus." : "Previous tokens & sessions in macOS Keychain will be removed.")
                         : (isID ? "Token & sesi sebelumnya di macOS Keychain tetap dipertahankan." : "Previous tokens & sessions in macOS Keychain will be kept."))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(keychainColor)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.pressed)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(palette.rim, lineWidth: 0.7)
                    )
            )

            HStack(spacing: 6) {
                Button(isID ? "Batal" : "Cancel") {
                    stateMachine.cancel()
                    onCancel()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.text2)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Capsule().fill(palette.pressed))

                Button {
                    stateMachine.goBackToStepOne()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(isID ? "Kembali" : "Back")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(palette.pressed))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Button {
                    if let decision = try? stateMachine.confirmSwitch() {
                        onConfirm(decision)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                        Text(isID ? "Ya, Pindah Sekarang" : "Confirm Switch")
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(
                            stateMachine.clearPreviousKeychainCredentials ? ThemePalette.danger : palette.accent
                        )
                    )
                }
                .buttonStyle(.plain)
                .disabled(!stateMachine.canConfirmFinal)
                .opacity(stateMachine.canConfirmFinal ? 1.0 : 0.45)
            }
        }
    }

    // MARK: - Profile Card Helper

    private func profileCard(
        label: String,
        selection: AcademicProfileSelection,
        isTarget: Bool
    ) -> some View {
        let tint = Color(hex: selection.campus.accentHintHex, fallback: palette.accent)

        return VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased())
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(isTarget ? tint : palette.text3)

            HStack(spacing: 7) {
                CampusLogoView(campusID: selection.campus.logoID, size: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text(selection.title(language: language))
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Text(selection.subtitle(language: language))
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.pressed)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(isTarget ? tint.opacity(0.55) : palette.rim, lineWidth: isTarget ? 1.0 : 0.6)
                )
        )
    }
}
