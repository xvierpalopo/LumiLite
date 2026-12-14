import LumiLiteCore
import SwiftUI

/// Compact, reassuring security transparency banner for campus account connection views.
/// Clearly states direct campus-server communication, zero password storage, local-only macOS Keychain
/// token storage, and zero developer-server telemetry, with a collapsible official domain list.
public struct SecurityTrustBannerView: View {
    private let campus: CampusProfile
    private let uiFacultyMode: UIFacultyMode?
    private let palette: ThemePalette
    private let language: AppLanguage

    @State private var isExpanded: Bool

    public init(
        campus: CampusProfile,
        uiFacultyMode: UIFacultyMode? = nil,
        palette: ThemePalette,
        language: AppLanguage = .id,
        isExpandedInitially: Bool = false
    ) {
        self.campus = campus
        self.uiFacultyMode = uiFacultyMode
        self.palette = palette
        self.language = language
        self._isExpanded = State(initialValue: isExpandedInitially)
    }

    public var body: some View {
        let isID = language == .id
        let domains = CampusOfficialDomainRegistry.officialDomains(
            for: campus,
            uiFacultyMode: uiFacultyMode
        )

        VStack(alignment: .leading, spacing: 6) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(alignment: .center, spacing: 7) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ThemePalette.charge)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(isID
                             ? "Koneksi Langsung & Aman ke Server \(campus.shortName)"
                             : "Direct & Secure \(campus.shortName) Server Connection")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(palette.foreground)
                            .lineLimit(1)

                        Text(isID
                             ? "Password SSO tidak disimpan · Token hanya di macOS Keychain perangkat ini"
                             : "SSO password never saved · Tokens stay in this Mac's Keychain only")
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 3) {
                        Text(isID ? "Domain resmi" : "Official domains")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(palette.text2)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(palette.text3)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(palette.pressed))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    trustGuaranteeGrid(isID: isID)

                    Divider()
                        .overlay(palette.rim)

                    HStack(spacing: 5) {
                        CampusLogoView(campusID: campus.logoID, size: 15)
                        Text(isID
                             ? "Daftar Domain Resmi \(campus.displayName)"
                             : "Official Verified \(campus.displayName) Domains")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(domains) { item in
                            HStack(spacing: 6) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 8.5))
                                    .foregroundStyle(ThemePalette.charge)

                                Text(item.host)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(palette.foreground)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                Text(item.roleLabel(language: language))
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(palette.text3)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(ThemePalette.charge.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(ThemePalette.charge.opacity(0.24), lineWidth: 0.75)
                )
        )
    }

    private func trustGuaranteeGrid(isID: Bool) -> some View {
        let points: [(icon: String, text: String)] = [
            (
                "network",
                isID
                    ? "Koneksi langsung ke server resmi \(campus.shortName) tanpa perantara."
                    : "Connects directly to official \(campus.shortName) servers with no proxy."
            ),
            (
                "key.slash",
                isID
                    ? "Password SSO tidak pernah disimpan ke disk, Keychain, atau UserDefaults."
                    : "SSO passwords are never saved to disk, Keychain, or UserDefaults."
            ),
            (
                "lock.laptopcomputer",
                isID
                    ? "Token sesi hanya tersimpan terenkripsi di macOS Keychain perangkat ini."
                    : "Session tokens are stored encrypted only in this Mac's Keychain."
            ),
            (
                "hand.raised.shield",
                isID
                    ? "Data tugas dan jadwal kuliah tidak pernah dikirim ke server pengembang."
                    : "Academic deadlines and schedules are never sent to developer servers."
            )
        ]

        return VStack(alignment: .leading, spacing: 3.5) {
            ForEach(points.indices, id: \.self) { idx in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: points[idx].icon)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(ThemePalette.charge)
                        .frame(width: 12)
                        .padding(.top, 1)

                    Text(points[idx].text)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
