import LumiLiteCore
import SwiftUI

/// Daily / Weekly / Monthly study leaderboard (Friends & Groups) with opt-in `shareStudy` privacy toggle.
public struct LeaderboardTabView: View {
    @Bindable var coordinator: SocialCoordinator
    let palette: ThemePalette
    let language: AppLanguage

    public init(
        coordinator: SocialCoordinator,
        palette: ThemePalette,
        language: AppLanguage = .en
    ) {
        self.coordinator = coordinator
        self.palette = palette
        self.language = language
    }

    private var isID: Bool { language == .id }

    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            shareStudyToggleRow

            HStack(spacing: 4) {
                ForEach(LeaderboardWindow.allCases) { window in
                    let selected = coordinator.selectedLeaderboardWindow == window
                    Button {
                        Task {
                            await coordinator.refreshLeaderboard(
                                window: window,
                                groupId: coordinator.selectedLeaderboardGroupId
                            )
                        }
                    } label: {
                        Text(windowLabel(window))
                            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? palette.onAccent : palette.text2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4.5)
                            .background(Capsule().fill(selected ? palette.accent : palette.raised))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !coordinator.groups.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        scopeChip(
                            title: isID ? "Semua Teman" : "Friends",
                            selected: coordinator.selectedLeaderboardGroupId == nil
                        ) {
                            Task {
                                await coordinator.refreshLeaderboard(
                                    window: coordinator.selectedLeaderboardWindow,
                                    groupId: nil
                                )
                            }
                        }
                        ForEach(coordinator.groups) { group in
                            scopeChip(
                                title: "\(group.emoji ?? "📚") \(group.name)",
                                selected: coordinator.selectedLeaderboardGroupId == group.id
                            ) {
                                Task {
                                    await coordinator.refreshLeaderboard(
                                        window: coordinator.selectedLeaderboardWindow,
                                        groupId: group.id
                                    )
                                }
                            }
                        }
                    }
                }
            }

            if coordinator.leaderboard.isEmpty {
                VStack(spacing: 4) {
                    Spacer(minLength: 10)
                    Text(isID ? "Belum ada data peringkat" : "No leaderboard data yet")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.text2)
                    Text(isID
                         ? "Aktifkan berbagi waktu belajar untuk muncul di papan peringkat."
                         : "Enable Share study time to publish your focus hours.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.text3)
                        .multilineTextAlignment(.center)
                    Spacer(minLength: 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(coordinator.leaderboard) { entry in
                            leaderboardRow(entry)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }

    // MARK: - Subviews

    private var shareStudyToggleRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(isID ? "Bagikan waktu belajar" : "Share study time")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Text(coordinator.shareStudyEnabled
                     ? (isID ? "Tersinkron saat mulai/jeda/selesai sesi" : "Syncs on session start/pause/finish")
                     : (isID ? "Hanya tersimpan lokal (privat)" : "Kept local only (private)"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(palette.text3)
            }
            Spacer()
            Toggle(
                "",
                isOn: Binding(
                    get: { coordinator.shareStudyEnabled },
                    set: { enabled in
                        Task { await coordinator.setShareStudy(enabled) }
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
    }

    private func leaderboardRow(_ entry: LeaderboardEntry) -> some View {
        HStack(spacing: 8) {
            Text("#\(entry.rank)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(entry.rank <= 3 ? palette.accent : palette.text3)
                .frame(width: 24, alignment: .leading)

            Text(entry.avatarEmoji ?? String(entry.displayName.prefix(1)).uppercased())
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.foreground)
                .frame(width: 22, height: 22)
                .background(Circle().fill(palette.pressed))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(entry.displayName)
                        .font(.system(size: 11.5, weight: entry.isCurrentUser ? .bold : .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    if entry.isCurrentUser {
                        Text(isID ? "Kamu" : "You")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(palette.onAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(palette.accent))
                    }
                }

                if entry.streakDays > 0 {
                    Text("\(entry.streakDays)d \(isID ? "beruntun" : "streak")")
                        .font(.system(size: 9.5))
                        .foregroundStyle(ThemePalette.warn)
                }
            }

            Spacer(minLength: 4)

            Text(StudyStreakStats.formatMinutes(entry.minutes))
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(palette.foreground)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(entry.isCurrentUser ? palette.pressed : palette.raised)
        )
    }

    private func scopeChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.foreground : palette.text2)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(selected ? palette.pressed : palette.raised))
        }
        .buttonStyle(.plain)
    }

    private func windowLabel(_ window: LeaderboardWindow) -> String {
        switch window {
        case .day: return isID ? "Harian" : "Daily"
        case .week: return isID ? "Mingguan" : "Weekly"
        case .month: return isID ? "Bulanan" : "Monthly"
        }
    }
}
