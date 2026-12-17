import AppKit
import LumiLiteCore
import SwiftUI

/// Settings › General › Updates. Real check against GitHub Releases (`UpdateChecker`), on demand only:
/// the Check button, or one check when this card appears and the cached answer is older than 30 minutes.
struct UpdatesSettingsView: View {
    let checker: UpdateChecker
    let palette: ThemePalette
    let isID: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                statusIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text2)
                }
                Spacer(minLength: 4)
                Button(checker.status == .checking ? (isID ? "Mengecek…" : "Checking…") : (isID ? "Cek" : "Check")) {
                    checker.check()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.onAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(palette.accent))
                .disabled(checker.status == .checking)
                .opacity(checker.status == .checking ? 0.6 : 1)
            }

            if let release = checker.availableRelease {
                VStack(alignment: .leading, spacing: 6) {
                    Text(release.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    let summary = release.notesSummary()
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    HStack(spacing: 6) {
                        if let dmg = release.dmgURL {
                            linkButton(isID ? "Unduh DMG" : "Download DMG", prominent: true, url: dmg)
                        }
                        linkButton(isID ? "Lihat rilis" : "Release page", prominent: release.dmgURL == nil, url: release.pageURL)
                        Spacer(minLength: 0)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.pressed))
            } else if checker.status == .offline || isFailure {
                linkButton(isID ? "Buka halaman rilis" : "Open releases page", prominent: false, url: GitHubReleaseParser.releasesPageURL)
            }
        }
        .onAppear { checker.checkIfStale() }
    }

    private var isFailure: Bool {
        if case .failed = checker.status { return true }
        return false
    }

    private var statusTitle: String {
        switch checker.status {
        case .idle, .upToDate: return checker.status == .idle ? "Lumi Lite" : (isID ? "Sudah versi terbaru" : "You're up to date")
        case .checking: return isID ? "Mengecek…" : "Checking…"
        case .available(let release): return isID ? "v\(release.version?.description ?? release.tagName) tersedia" : "v\(release.version?.description ?? release.tagName) available"
        case .noRelease: return isID ? "Belum ada rilis" : "No release published yet"
        case .offline: return isID ? "Sedang offline" : "You're offline"
        case .failed(let message): return message
        }
    }

    private var subtitle: String {
        var parts = [isID ? "Versi \(checker.currentVersionString)" : "Version \(checker.currentVersionString)"]
        if let last = checker.lastChecked {
            let relative = RelativeDateTimeFormatter()
            relative.locale = Locale(identifier: isID ? "id_ID" : "en_US")
            relative.unitsStyle = .short
            parts.append((isID ? "dicek " : "checked ") + relative.localizedString(for: last, relativeTo: Date()))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var statusIcon: some View {
        let (symbol, color): (String, Color) = {
            switch checker.status {
            case .available: return ("arrow.down.circle.fill", palette.accent)
            case .upToDate: return ("checkmark.circle.fill", palette.chargeColor)
            case .offline: return ("wifi.slash", palette.text3)
            case .failed: return ("exclamationmark.triangle.fill", palette.warnColor)
            default: return ("arrow.triangle.2.circlepath", palette.text3)
            }
        }()
        Image(systemName: symbol)
            .font(.system(size: 16))
            .foregroundStyle(color)
            .frame(width: 20)
    }

    private func linkButton(_ title: String, prominent: Bool, url: URL) -> some View {
        Button(title) {
            // Only github.com/xvierpalopo/LumiLite links reach here (GitHubReleaseParser.trustedURL).
            NSWorkspace.shared.open(url)
        }
        .buttonStyle(.plain)
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(prominent ? palette.onAccent : palette.foreground)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(prominent ? palette.accent : palette.raised))
    }
}
