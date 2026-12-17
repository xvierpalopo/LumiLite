import LumiLiteCore
import SwiftUI

/// People › Ranks: Friends or one group, day / week / month, medals, "You" highlighted, streaks,
/// weekly goal badge, who is studying right now.
struct RanksPageView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    private var people: PeopleCoordinator { viewModel.peopleCoordinator }
    private var social: SocialCoordinator { viewModel.socialCoordinator }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        PeoplePageView(page: .ranks, viewModel: viewModel, palette: palette) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    controls
                    if !social.shareStudyEnabled {
                        PeopleBanner(text: isID ? "Waktu belajarmu tidak dibagikan, jadi kamu tidak muncul di peringkat. Nyalakan di Profil."
                                                : "Your study time isn't shared, so you don't show up in ranks. Turn it on in Profile.",
                                     tint: palette.warnColor)
                    }
                    studyingNow
                    board
                }
                .padding(.bottom, 10)
            }
        }
        .task { await social.refreshLeaderboard(window: social.selectedLeaderboardWindow, groupId: social.selectedLeaderboardGroupId) }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            Menu {
                Button(isID ? "Teman" : "Friends") { reload(group: nil) }
                if !social.groups.filter({ !$0.pendingInvite }).isEmpty {
                    Divider()
                    ForEach(social.groups.filter { !$0.pendingInvite }) { g in
                        Button(g.name) { reload(group: g.id) }
                    }
                }
            } label: {
                Text(scopeTitle).font(.system(size: 11, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(isID ? "Peringkat sebuah grup" : "Rank a group")
            Spacer()
            Picker("", selection: Binding(get: { social.selectedLeaderboardWindow }, set: { w in
                Task { await social.refreshLeaderboard(window: w, groupId: social.selectedLeaderboardGroupId) }
            })) {
                Text(isID ? "Hari" : "Day").tag(LeaderboardWindow.day)
                Text(isID ? "Minggu" : "Week").tag(LeaderboardWindow.week)
                Text(isID ? "Bulan" : "Month").tag(LeaderboardWindow.month)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 170)
        }
    }

    private var scopeTitle: String {
        if let gid = social.selectedLeaderboardGroupId, let g = social.groups.first(where: { $0.id == gid }) { return g.name }
        return isID ? "Teman" : "Friends"
    }

    private func reload(group: String?) {
        Task { await social.refreshLeaderboard(window: social.selectedLeaderboardWindow, groupId: group) }
    }

    @ViewBuilder
    private var studyingNow: some View {
        let summary = social.studyingNowSummary()
        if !summary.faceIds.isEmpty {
            PeopleSection(palette: palette, title: isID ? "Sedang belajar" : "Studying now") {
                HStack(spacing: -6) {
                    ForEach(summary.faceIds.prefix(8), id: \.self) { id in
                        PeopleAvatar(profile: people.profile(for: id), size: 24).help(people.displayName(id))
                    }
                    Text("  \(summary.faceIds.count)").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(palette.chargeColor)
                }
            }
        }
    }

    @ViewBuilder
    private var board: some View {
        let entries = social.leaderboard
        PeopleSection(palette: palette, title: windowTitle) {
            if entries.isEmpty {
                Text(social.isBusy ? (isID ? "Memuat…" : "Loading…") : (isID ? "Belum ada waktu belajar di periode ini." : "No study time in this period yet."))
                    .font(.system(size: 10.5)).foregroundStyle(palette.text3)
            }
            ForEach(entries) { e in
                row(e)
            }
        }
    }

    private var windowTitle: String {
        switch social.selectedLeaderboardWindow {
        case .day: return isID ? "Hari ini" : "Today"
        case .week: return isID ? "7 hari terakhir" : "Last 7 days"
        case .month: return isID ? "30 hari terakhir" : "Last 30 days"
        }
    }

    private func row(_ e: LeaderboardEntry) -> some View {
        let profile = people.profile(for: e.userId) ?? SocialProfile(id: e.userId, username: e.username, displayName: e.displayName, avatarEmoji: e.avatarEmoji)
        let live = social.studyPresences[e.userId]?.state.lowercased() == "studying"
        let goalGroup = social.selectedLeaderboardGroupId.flatMap { gid in people.groups.first { $0.id == gid } }
        return HStack(spacing: 7) {
            Text(medal(e.rank)).font(.system(size: e.rank <= 3 ? 14 : 11, weight: .bold)).foregroundStyle(palette.text2).frame(width: 22)
            PeopleAvatar(profile: profile, size: 24, presence: live ? .online : nil)
            VStack(alignment: .leading, spacing: 0) {
                Text(e.isCurrentUser ? (isID ? "Kamu" : "You") : e.displayName)
                    .font(.system(size: 11.5, weight: e.isCurrentUser ? .bold : .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                HStack(spacing: 5) {
                    if e.streakDays > 0 { Text("🔥 \(e.streakDays)" + (isID ? " hari" : "d")) }
                    if let gm = goalGroup?.goalMinutes, gm > 0 { Text("🎯 \(people.goalDaysMet(userId: e.userId, goalMinutes: gm))/7") }
                    if live { Text(isID ? "belajar sekarang" : "studying now").foregroundStyle(palette.chargeColor) }
                }
                .font(.system(size: 9.5)).foregroundStyle(palette.text3)
            }
            Spacer()
            Text(PeopleText.minutes(e.minutes)).font(.system(size: 11.5, weight: .bold, design: .rounded)).foregroundStyle(palette.foreground)
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(e.isCurrentUser ? palette.accent.opacity(0.16) : Color.clear))
    }

    private func medal(_ rank: Int) -> String {
        switch rank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return "\(rank)"
        }
    }
}
