import AppKit
import LumiLiteCore
import SwiftUI

// MARK: - Shared header for LMS-extras pages

struct CampusExtrasStatusBar: View {
    @Bindable var viewModel: NotchViewModel
    let title: String
    let palette: ThemePalette
    var trailing: AnyView? = nil

    private var hub: CampusHubStore { viewModel.campusHub }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 10.5, weight: .bold)).foregroundStyle(palette.foreground)
            Text("· " + CampusFormat.synced(hub.lastExtrasSyncedAt, isID: isID, now: viewModel.currentMinuteDate))
                .font(.system(size: 9.5)).foregroundStyle(palette.text2).lineLimit(1)
            Spacer(minLength: 4)
            if let trailing { trailing }
            if hub.isRefreshingExtras || viewModel.unifiedSSOSyncService.isSyncing {
                ProgressView().controlSize(.mini)
            } else {
                Button {
                    refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(palette.pressed))
                }
                .buttonStyle(.plain)
                .help(isID ? "Muat ulang" : "Refresh")
            }
        }
        .campusRow(palette)
    }

    /// Token accounts refresh over REST; SSO-WebView accounts go through the 1-door sync.
    private func refresh() {
        let restMode = viewModel.uiLMSProvider?.scele.activeAuthMode == .restToken
            || viewModel.moodleLMSProvider?.activeAuthMode == .restToken
            || viewModel.uiLMSProvider?.emas3.activeAuthMode == .restToken
        if restMode {
            Task { await viewModel.refreshCampusExtrasIfNeeded(force: true) }
        } else {
            viewModel.triggerUnifiedCampusSSOSync()
        }
    }
}

private struct CampusNotConnectedNote: View {
    let isID: Bool
    let palette: ThemePalette
    let viewModel: NotchViewModel

    var body: some View {
        VStack(spacing: 6) {
            CampusEmptyState(
                systemImage: "lock.fill",
                title: isID ? "Belum ada data dari LMS" : "Nothing from your LMS yet",
                subtitle: isID ? "Sinkronkan sekali lewat SSO kampus untuk membaca notifikasi, nilai, dan forum." : "Sync once with your campus SSO to read notifications, grades and forums.",
                palette: palette
            )
            CampusChipButton(label: isID ? "Sinkron sekarang" : "Sync now", prominent: true, palette: palette) {
                viewModel.triggerUnifiedCampusSSOSync()
            }
            Spacer(minLength: 6)
        }
    }
}

private struct CampusUnavailableNote: View {
    let text: String
    let palette: ThemePalette

    var body: some View {
        Text(text)
            .font(.system(size: 9.5))
            .foregroundStyle(palette.text3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .campusRow(palette)
    }
}

// MARK: - Inbox

/// Campus › Inbox: Notifications, "New on course pages" ({n} new materials), "New grade in {course}".
struct CampusInboxPage: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var openedID: String?

    private var hub: CampusHubStore { viewModel.campusHub }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        let now = viewModel.currentMinuteDate
        let notifications = hub.notifications
        let fresh = hub.freshMaterials
        let gradeNotices = hub.newGradeNotices(now: now)
        let unread = hub.inboxUnreadCount(now: now)

        VStack(alignment: .leading, spacing: 5) {
            CampusExtrasStatusBar(
                viewModel: viewModel,
                title: unread > 0 ? (isID ? "\(unread) belum dibaca" : "\(unread) unread") : "Inbox",
                palette: palette,
                trailing: unread > 0 ? AnyView(CampusChipButton(label: isID ? "Tandai semua dibaca" : "Mark all read", palette: palette) {
                    hub.markAllInboxRead(now: now)
                }) : nil
            )

            if hub.lastExtrasSyncedAt == nil {
                CampusNotConnectedNote(isID: isID, palette: palette, viewModel: viewModel)
            } else if notifications.isEmpty && fresh.isEmpty && gradeNotices.isEmpty {
                CampusEmptyState(systemImage: "tray", title: isID ? "Tidak ada notifikasi" : "No notifications", palette: palette)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        if !gradeNotices.isEmpty {
                            CampusSectionHeader(title: isID ? "Nilai baru" : "New grades", palette: palette)
                            ForEach(gradeNotices) { notice in
                                Button {
                                    hub.customization.markGradesSeen([notice.id])
                                    if let url = notice.grade.url { NSWorkspace.shared.open(url) }
                                } label: {
                                    HStack(spacing: 7) {
                                        Circle().fill(palette.legibleAccent).frame(width: 6, height: 6)
                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(isID ? "Nilai baru di \(hub.displayName(for: notice.grade.course))" : "New grade in \(hub.displayName(for: notice.grade.course))")
                                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                                            Text(notice.grade.name).font(.system(size: 9.5)).foregroundStyle(palette.text3).lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        Text(hub.customization.state.gradesHidden ? "••••" : notice.grade.displayValue)
                                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(palette.legibleAccent)
                                    }
                                    .campusRow(palette)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !fresh.isEmpty {
                            CampusSectionHeader(title: isID ? "Baru di halaman mata kuliah" : "New on course pages", palette: palette)
                            ForEach(fresh.prefix(6)) { item in
                                Button {
                                    hub.customization.markInboxRead([item.id])
                                    if let url = item.url { NSWorkspace.shared.open(url) }
                                } label: {
                                    HStack(spacing: 7) {
                                        Circle().fill(palette.infoColor).frame(width: 6, height: 6)
                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(isID ? "Baru di \(hub.displayName(for: item.course))" : "New in \(hub.displayName(for: item.course))")
                                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                                            Text(item.count == 1 ? (isID ? "1 materi baru" : "1 new material") : (isID ? "\(item.count) materi baru" : "\(item.count) new materials"))
                                                .font(.system(size: 9.5)).foregroundStyle(palette.text3)
                                        }
                                        Spacer(minLength: 4)
                                        Text(item.source.displayName).font(.system(size: 9.5)).foregroundStyle(palette.text3)
                                        Image(systemName: "arrow.up.right.square").font(.system(size: 11)).foregroundStyle(palette.text2)
                                    }
                                    .campusRow(palette)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !notifications.isEmpty {
                            CampusSectionHeader(title: isID ? "Notifikasi" : "Notifications", trailing: "\(notifications.count)", palette: palette)
                            ForEach(notifications) { item in
                                notificationRow(item, now: now)
                            }
                        }

                        if hub.unavailableExtrasSections.contains("notifications") {
                            CampusUnavailableNote(text: isID ? "LMS ini tidak membagikan notifikasi ke aplikasi." : "This LMS doesn't share notifications with apps.", palette: palette)
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private func notificationRow(_ item: CampusNotification, now: Date) -> some View {
        let unread = hub.isUnread(item)
        let isOpen = openedID == item.id
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                openedID = isOpen ? nil : item.id
                if unread { hub.customization.markInboxRead([item.id]) }
            } label: {
                HStack(alignment: .top, spacing: 7) {
                    Circle().fill(unread ? palette.accent : Color.clear).frame(width: 6, height: 6).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(item.subject)
                            .font(.system(size: 11, weight: unread ? .bold : .medium))
                            .foregroundStyle(palette.foreground)
                            .lineLimit(isOpen ? 4 : 1)
                        Text("\(item.source.displayName) · \(CampusDueSections.relative(item.createdAt, now: now, isID: isID))")
                            .font(.system(size: 9.5)).foregroundStyle(palette.text3)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(palette.text3)
                }
            }
            .buttonStyle(.plain)

            if isOpen {
                if !item.text.isEmpty && item.text != item.subject {
                    Text(item.text)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 13)
                }
                HStack(spacing: 5) {
                    Spacer().frame(width: 8)
                    if hub.isUnread(item) {
                        CampusChipButton(label: isID ? "Tandai dibaca" : "Mark as read", systemImage: "checkmark", palette: palette) {
                            hub.customization.markInboxRead([item.id])
                        }
                    }
                    if let url = item.url {
                        CampusChipButton(label: isID ? "Buka di browser" : "Open in browser", systemImage: "safari", palette: palette) {
                            hub.customization.markInboxRead([item.id])
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        .campusRow(palette)
    }
}

// MARK: - Grades

/// Campus › Grades: per-course groups with course total, items, weight, range, percentage and feedback.
struct CampusGradesPage: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var expandedCourses: Set<String> = []

    private var hub: CampusHubStore { viewModel.campusHub }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        let groups = hub.gradesByCourse
        let hidden = hub.customization.state.gradesHidden
        let gradedCount = groups.reduce(0) { $0 + $1.items.count }

        VStack(alignment: .leading, spacing: 5) {
            CampusExtrasStatusBar(
                viewModel: viewModel,
                title: isID ? "\(gradedCount) nilai" : "\(gradedCount) grades",
                palette: palette,
                trailing: AnyView(CampusChipButton(label: hidden ? (isID ? "Tampilkan" : "Show") : (isID ? "Sembunyikan" : "Hide"),
                                                   systemImage: hidden ? "eye" : "eye.slash", palette: palette) {
                    hub.customization.setGradesHidden(!hidden)
                })
            )

            if hub.lastExtrasSyncedAt == nil {
                CampusNotConnectedNote(isID: isID, palette: palette, viewModel: viewModel)
            } else if groups.isEmpty {
                CampusEmptyState(
                    systemImage: "rosette",
                    title: hub.unavailableExtrasSections.contains("grades")
                        ? (isID ? "LMS ini tidak membagikan nilai ke aplikasi" : "This LMS doesn't share grades with apps")
                        : (isID ? "Belum ada nilai" : "No grades yet"),
                    palette: palette
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(groups) { group in
                            courseGroup(group, hidden: hidden)
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private func courseGroup(_ group: CampusCourseGrades, hidden: Bool) -> some View {
        let isOpen = expandedCourses.contains(group.id)
        let isTA = hub.customization.isTA(code: group.course.shortName, name: group.course.fullName)
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                if isOpen { expandedCourses.remove(group.id) } else { expandedCourses.insert(group.id) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 8.5, weight: .bold)).foregroundStyle(palette.text3)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(hub.displayName(for: group.course)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                            if isTA { TABadge(palette: palette) }
                        }
                        Text("\(group.course.shortName) · \(group.source.displayName) · " + (group.items.count == 1 ? (isID ? "1 komponen" : "1 item") : (isID ? "\(group.items.count) komponen" : "\(group.items.count) items")))
                            .font(.system(size: 9.5)).foregroundStyle(palette.text3).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if let total = group.total {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(isID ? "Total" : "Total").font(.system(size: 8.5)).foregroundStyle(palette.text3)
                            Text(hidden ? "••••" : total.displayValue)
                                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                .foregroundStyle(palette.legibleAccent)
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            if isOpen {
                ForEach(group.items) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.name).font(.system(size: 10.5, weight: .medium)).foregroundStyle(palette.foreground).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(hidden ? "••••" : item.displayValue)
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(palette.legibleAccent)
                            CampusOpenLinkButton(url: item.url, palette: palette)
                        }
                        let meta = [
                            item.weight.isEmpty ? nil : (isID ? "Bobot \(item.weight)" : "Weight \(item.weight)"),
                            item.percentage.isEmpty || hidden ? nil : item.percentage,
                            item.range.isEmpty ? nil : (isID ? "Rentang \(item.range)" : "Range \(item.range)"),
                            item.gradedAt.map { CampusFormat.day($0, isID: isID) }
                        ].compactMap { $0 }
                        if !meta.isEmpty {
                            Text(meta.joined(separator: " · ")).font(.system(size: 9)).foregroundStyle(palette.text3)
                        }
                        if !item.feedback.isEmpty && !hidden {
                            Text(item.feedback)
                                .font(.system(size: 9.5))
                                .foregroundStyle(palette.text2)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.leading, 14)
                    .padding(.vertical, 2)
                }
                if let url = URL(string: group.source.baseURL.absoluteString + "/grade/report/user/index.php?id=\(group.course.id)") {
                    CampusChipButton(label: isID ? "Buka laporan nilai" : "Open grade report", systemImage: "arrow.up.right", palette: palette) {
                        NSWorkspace.shared.open(url)
                    }
                    .padding(.leading, 14)
                }
            }
        }
        .campusRow(palette)
    }
}

// MARK: - Forum

/// Campus › Forum: announcements and discussions (last 14 days), expandable post body, open in LMS.
struct CampusForumPage: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var filter: ForumFilter = .all
    @State private var openedID: String?

    enum ForumFilter: String, CaseIterable, Identifiable {
        case all, announcements, discussions
        var id: String { rawValue }
    }

    private var hub: CampusHubStore { viewModel.campusHub }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        let now = viewModel.currentMinuteDate
        let posts = hub.forumPosts.filter { post in
            switch filter {
            case .all: return true
            case .announcements: return post.isAnnouncement
            case .discussions: return !post.isAnnouncement
            }
        }

        VStack(alignment: .leading, spacing: 5) {
            CampusExtrasStatusBar(viewModel: viewModel, title: "Forum", palette: palette)

            HStack(spacing: 4) {
                ForEach(ForumFilter.allCases) { item in
                    let active = filter == item
                    Button(title(item)) { filter = item }
                        .buttonStyle(.plain)
                        .font(.system(size: 9.5, weight: active ? .bold : .medium))
                        .foregroundStyle(active ? palette.onAccent : palette.text2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(active ? palette.accent : palette.raised))
                }
                Spacer(minLength: 0)
            }

            if hub.lastExtrasSyncedAt == nil {
                CampusNotConnectedNote(isID: isID, palette: palette, viewModel: viewModel)
            } else if posts.isEmpty {
                CampusEmptyState(
                    systemImage: "bubble.left.and.bubble.right",
                    title: hub.unavailableExtrasSections.contains("forums")
                        ? (isID ? "LMS ini tidak membagikan forum ke aplikasi" : "This LMS doesn't share forums with apps")
                        : (isID ? "Tidak ada postingan baru dalam dua minggu" : "No new posts in the last two weeks"),
                    palette: palette
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(posts) { post in
                            postRow(post, now: now)
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private func title(_ filter: ForumFilter) -> String {
        switch filter {
        case .all: return isID ? "Semua" : "All"
        case .announcements: return isID ? "Pengumuman" : "Announcements"
        case .discussions: return isID ? "Diskusi" : "Discussions"
        }
    }

    private func postRow(_ post: CampusForumPost, now: Date) -> some View {
        let isOpen = openedID == post.id
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                openedID = isOpen ? nil : post.id
            } label: {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: post.isAnnouncement ? "megaphone.fill" : "bubble.left.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(post.isAnnouncement ? palette.warnColor : palette.infoColor)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(post.subject).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(isOpen ? 3 : 1)
                        Text("\(hub.displayName(for: post.course)) · \(post.forumName)")
                            .font(.system(size: 9.5)).foregroundStyle(palette.text3).lineLimit(1)
                        HStack(spacing: 3) {
                            if !post.author.isEmpty { Text(post.author) }
                            Text("· " + (isID ? "Diposting \(CampusDueSections.relative(post.postedAt, now: now, isID: true))" : "Posted \(CampusDueSections.relative(post.postedAt, now: now, isID: false))"))
                            Text("· " + (post.replies == 0 ? (isID ? "Belum ada balasan" : "No replies yet")
                                         : post.replies == 1 ? (isID ? "1 balasan" : "1 reply") : (isID ? "\(post.replies) balasan" : "\(post.replies) replies")))
                        }
                        .font(.system(size: 9)).foregroundStyle(palette.text3).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(palette.text3)
                }
            }
            .buttonStyle(.plain)

            if isOpen {
                if !post.message.isEmpty {
                    Text(post.message)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 17)
                }
                if let url = post.url {
                    CampusChipButton(label: isID ? "Buka di \(post.source.displayName)" : "Open in \(post.source.displayName)", systemImage: "arrow.up.right", palette: palette) {
                        NSWorkspace.shared.open(url)
                    }
                    .padding(.leading, 17)
                }
            }
        }
        .campusRow(palette)
    }
}
