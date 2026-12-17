import LumiLiteCore
import SwiftUI

/// People › Friends: requests, friends with live study status, search to add, blocked list.
struct FriendsPageView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var filter = ""
    @State private var findQuery = ""
    @State private var showFind = false
    @State private var showBlocked = false
    @State private var confirmRemove: SocialProfile?

    private var people: PeopleCoordinator { viewModel.peopleCoordinator }
    private var social: SocialCoordinator { viewModel.socialCoordinator }
    private var isID: Bool { viewModel.settings.language == .id }
    private var me: String { social.currentUserId ?? "" }

    var body: some View {
        PeoplePageView(page: .friends, viewModel: viewModel, palette: palette) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    searchBar
                    if showFind { findPeople }
                    requests
                    friendsList
                    blockedSection
                }
                .padding(.bottom, 10)
            }
        }
        .confirmationDialog(isID ? "Hapus teman?" : "Remove friend?", isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            if let p = confirmRemove {
                Button((isID ? "Hapus " : "Remove ") + p.effectiveDisplayName, role: .destructive) {
                    Task { await social.declineOrRemoveFriendship(peerId: p.id) }
                }
            }
        }
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: 6) {
            PeopleField(palette: palette, placeholder: isID ? "Cari teman" : "Search friends", text: $filter)
            PeopleButton(palette: palette, title: isID ? "Tambah" : "Add", icon: showFind ? "xmark" : "person.badge.plus", kind: showFind ? .secondary : .primary) {
                showFind.toggle()
                findQuery = ""
            }
        }
    }

    private var findPeople: some View {
        PeopleSection(palette: palette, title: isID ? "Cari orang" : "Find people") {
            PeopleField(palette: palette, prefix: "@", placeholder: isID ? "username (min. 2 huruf)" : "username (2+ letters)", text: $findQuery) {
                Task { await social.searchUsers(query: findQuery) }
            }
            .onChange(of: findQuery) { _, q in
                let query = q
                Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard query == findQuery, query.trimmingCharacters(in: .whitespaces).count >= 2 else { return }
                    await social.searchUsers(query: query)
                }
            }
            if findQuery.trimmingCharacters(in: .whitespaces).count >= 2 {
                if social.searchResults.isEmpty && !social.isBusy {
                    Text(isID ? "Tidak ada yang cocok." : "No one matches that.").font(.system(size: 10.5)).foregroundStyle(palette.text3)
                }
                ForEach(social.searchResults.filter { $0.id != me }) { p in
                    HStack(spacing: 7) {
                        PeopleAvatar(profile: p, size: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(p.effectiveDisplayName).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground)
                            Text("@\(p.username)").font(.system(size: 10)).foregroundStyle(palette.text3)
                        }
                        Spacer()
                        if let rel = relation(p.id) {
                            Text(rel).font(.system(size: 10, weight: .medium)).foregroundStyle(palette.text3)
                        } else {
                            PeopleButton(palette: palette, title: isID ? "Tambah" : "Add", kind: .primary) {
                                Task { await social.sendFriendRequest(to: p.id) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func relation(_ id: String) -> String? {
        guard let entry = social.friends.first(where: { $0.peerId(for: me) == id }) else { return nil }
        if entry.status == .accepted { return isID ? "Teman" : "Friends" }
        return entry.isIncomingRequest(for: me) ? (isID ? "Minta pertemanan" : "Wants to be friends") : (isID ? "Terkirim" : "Requested")
    }

    // MARK: Requests

    @ViewBuilder
    private var requests: some View {
        let pending = social.friends.filter { $0.status == .pending }
        let incoming = pending.filter { $0.isIncomingRequest(for: me) }
        let outgoing = pending.filter { !$0.isIncomingRequest(for: me) }
        if !incoming.isEmpty {
            PeopleSection(palette: palette, title: (isID ? "Permintaan" : "Requests") + " · \(incoming.count)") {
                ForEach(incoming) { e in
                    requestRow(e, incoming: true)
                }
            }
        }
        if !outgoing.isEmpty {
            PeopleSection(palette: palette, title: isID ? "Dikirim olehmu" : "Sent by you") {
                ForEach(outgoing) { e in
                    requestRow(e, incoming: false)
                }
            }
        }
    }

    private func requestRow(_ e: FriendEntry, incoming: Bool) -> some View {
        let p = e.peerProfile ?? SocialProfile(id: e.peerId(for: me))
        return HStack(spacing: 7) {
            PeopleAvatar(profile: p, size: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(p.effectiveDisplayName).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground)
                Text(p.username.isEmpty ? "" : "@\(p.username)").font(.system(size: 10)).foregroundStyle(palette.text3)
            }
            Spacer()
            if incoming {
                PeopleButton(palette: palette, title: isID ? "Terima" : "Accept", kind: .primary) {
                    Task { await social.acceptFriendRequest(e.id) }
                }
                PeopleButton(palette: palette, title: isID ? "Tolak" : "Decline") {
                    Task { await people.cancelOrDecline(friendshipId: e.id) }
                }
            } else {
                PeopleButton(palette: palette, title: isID ? "Batalkan" : "Cancel") {
                    Task { await people.cancelOrDecline(friendshipId: e.id) }
                }
            }
        }
    }

    // MARK: Friends

    private var sortedFriends: [(FriendEntry, SocialProfile)] {
        let q = filter.trimmingCharacters(in: .whitespaces).lowercased()
        let unread = people.unreadDM
        let last = people.lastDMActivity
        let studying = Set(social.friends.compactMap { e -> String? in
            let p = e.peerProfile ?? SocialProfile(id: e.peerId(for: me))
            return presence(e, p)?.state.lowercased() == "studying" ? p.id : nil
        })
        return social.friends.filter { $0.status == .accepted }.compactMap { e -> (FriendEntry, SocialProfile)? in
            let p = e.peerProfile ?? SocialProfile(id: e.peerId(for: me))
            if !q.isEmpty && !p.effectiveDisplayName.lowercased().contains(q) && !p.username.lowercased().contains(q) { return nil }
            return (e, p)
        }
        .sorted { a, b in
            func rank(_ x: (FriendEntry, SocialProfile)) -> Int {
                if studying.contains(x.1.id) { return 0 }
                if (unread[x.1.id] ?? 0) > 0 { return 1 }
                return x.1.effectivePresence() == .offline ? 3 : 2
            }
            let ra = rank(a), rb = rank(b)
            if ra != rb { return ra < rb }
            let la = last[a.1.id] ?? .distantPast, lb = last[b.1.id] ?? .distantPast
            if la != lb { return la > lb }
            return a.1.effectiveDisplayName.localizedCaseInsensitiveCompare(b.1.effectiveDisplayName) == .orderedAscending
        }
    }

    private func presence(_ e: FriendEntry, _ p: SocialProfile) -> FriendPresence? {
        social.studyPresences[p.id] ?? e.liveStudyPresence
    }

    @ViewBuilder
    private var friendsList: some View {
        let list = sortedFriends
        let total = social.friends.filter { $0.status == .accepted }.count
        PeopleSection(palette: palette, title: (isID ? "Teman" : "Friends") + " · \(total)") {
            if total == 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isID ? "Belum ada teman." : "No friends yet.").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground)
                    Text(isID ? "Tambahkan lewat username mereka, lalu kalian bisa chat, telepon, dan belajar bareng."
                              : "Add someone by their username, then you can chat, call and study together.")
                        .font(.system(size: 10.5)).foregroundStyle(palette.text2)
                }
            } else if list.isEmpty {
                Text(isID ? "Tidak ada yang cocok." : "No one matches that.").font(.system(size: 10.5)).foregroundStyle(palette.text3)
            }
            ForEach(list, id: \.1.id) { pair in
                friendRow(pair.0, pair.1)
            }
        }
    }

    private func friendRow(_ e: FriendEntry, _ p: SocialProfile) -> some View {
        let unread = people.unreadDM[p.id] ?? 0
        let state = p.effectivePresence()
        return HStack(spacing: 7) {
            PeopleAvatar(profile: p, size: 28, presence: state, speaking: people.calls.isSpeaking(p.id))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(p.effectiveDisplayName).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                    if let status = p.status, !status.isEmpty {
                        Text(status).font(.system(size: 9.5)).foregroundStyle(palette.text3).lineLimit(1)
                    }
                }
                StudyStatusLine(palette: palette, isID: isID, presence: presence(e, p), profileState: state, activity: e.freshActivityText())
            }
            Spacer(minLength: 4)
            if unread > 0 {
                Text("\(min(unread, 99))").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                    .background(Capsule().fill(ThemePalette.danger))
            }
            PeopleIconButton(palette: palette, icon: "bubble.left.fill", help: isID ? "Chat" : "Message") {
                Task { await people.open(.direct(p.id)) }
            }
            PeopleIconButton(palette: palette, icon: "phone.fill", help: isID ? "Panggilan suara" : "Voice call", tint: ThemePalette.charge) {
                Task { await people.calls.startCall(to: p.id) }
            }
            .disabled(people.calls.isBusy)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { Task { await people.open(.direct(p.id)) } }
        .contextMenu {
            Button(isID ? "Kirim pesan" : "Message") { Task { await people.open(.direct(p.id)) } }
            Button(isID ? "Telepon" : "Call") { Task { await people.calls.startCall(to: p.id) } }
            Divider()
            Button(isID ? "Hapus teman" : "Remove friend", role: .destructive) { confirmRemove = p }
            Button(isID ? "Blokir" : "Block", role: .destructive) { Task { await people.block(p.id) } }
        }
    }

    // MARK: Blocked

    @ViewBuilder
    private var blockedSection: some View {
        if !people.blocked.isEmpty {
            DisclosureGroup(isExpanded: $showBlocked) {
                ForEach(people.blocked) { p in
                    HStack(spacing: 7) {
                        PeopleAvatar(profile: p, size: 22)
                        Text(p.effectiveDisplayName).font(.system(size: 11)).foregroundStyle(palette.foreground)
                        Spacer()
                        PeopleButton(palette: palette, title: isID ? "Buka blokir" : "Unblock") { Task { await people.unblock(p.id) } }
                    }
                }
            } label: {
                Text((isID ? "Diblokir" : "Blocked") + " · \(people.blocked.count)")
                    .font(.system(size: 9.5, weight: .bold)).foregroundStyle(palette.text3)
            }
        }
    }
}
