import LumiLiteCore
import SwiftUI

/// Friends list, incoming requests, user search, and 1-on-1 quick chat.
/// Computes friend study duration locally from `startedAt` ONLY while visible (0 active timers when closed).
public struct FriendsTabView: View {
    @Bindable var coordinator: SocialCoordinator
    let palette: ThemePalette
    let language: AppLanguage

    @State private var searchQuery: String = ""
    @State private var hasSearched: Bool = false
    @State private var selectedChatPeerId: String? = nil
    @State private var draftMessage: String = ""
    @State private var displayNow: Date = Date()
    @State private var isVisible: Bool = false
    @State private var durationRefreshTimer: Timer? = nil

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

    private var currentUserId: String {
        coordinator.currentUserId ?? ""
    }

    private var incomingRequests: [FriendEntry] {
        coordinator.friends.filter { $0.isIncomingRequest(for: currentUserId) }
    }

    private var outgoingRequests: [FriendEntry] {
        coordinator.friends.filter { $0.status == .pending && $0.requesterId == currentUserId }
    }

    private var acceptedFriends: [FriendEntry] {
        coordinator.friends
            .filter { $0.status == .accepted }
            .sorted { lhs, rhs in
                let lStudy = lhs.liveStudyPresence?.isStudying == true ? 2 : (lhs.peerProfile?.effectivePresence(now: displayNow) == .online ? 1 : 0)
                let rStudy = rhs.liveStudyPresence?.isStudying == true ? 2 : (rhs.peerProfile?.effectivePresence(now: displayNow) == .online ? 1 : 0)
                if lStudy != rStudy { return lStudy > rStudy }
                let lName = lhs.peerProfile?.effectiveDisplayName ?? lhs.peerId(for: currentUserId)
                let rName = rhs.peerProfile?.effectiveDisplayName ?? rhs.peerId(for: currentUserId)
                return lName.localizedCaseInsensitiveCompare(rName) == .orderedAscending
            }
    }

    private var hasStudyingFriends: Bool {
        acceptedFriends.contains { $0.liveStudyPresence?.isStudying == true && $0.liveStudyPresence?.startedAt != nil }
    }

    public var body: some View {
        Group {
            if let peerId = selectedChatPeerId {
                quickChatPane(peerId: peerId)
            } else {
                friendsListPane
            }
        }
        .onAppear {
            isVisible = true
            displayNow = Date()
            updateDurationTimer()
        }
        .onDisappear {
            isVisible = false
            invalidateDurationTimer()
        }
        .onChange(of: hasStudyingFriends) { _, _ in
            updateDurationTimer()
        }
    }

    // MARK: - Friends List & Search

    private var friendsListPane: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                TextField(isID ? "Cari username teman..." : "Search username to add...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                    .onSubmit { runSearch() }

                Button {
                    runSearch()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(palette.accent))
                }
                .buttonStyle(.plain)
                .disabled(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).count < 2)
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if hasSearched && coordinator.searchResults.isEmpty {
                        Text(isID ? "Pengguna tidak ditemukan." : "No users found.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text3)
                            .padding(.vertical, 4)
                    } else if !coordinator.searchResults.isEmpty {
                        sectionHeader(isID ? "Hasil Pencarian" : "Search Results")
                        ForEach(coordinator.searchResults) { profile in
                            HStack(spacing: 8) {
                                avatarBadge(emoji: profile.avatarEmoji, fallback: profile.effectiveDisplayName)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(profile.effectiveDisplayName)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(palette.foreground)
                                        .lineLimit(1)
                                    Text("@\(profile.username)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.text3)
                                }
                                Spacer()
                                Button(isID ? "Tambah" : "Add") {
                                    Task { await coordinator.sendFriendRequest(to: profile.id) }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.onAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(palette.accent))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                        }
                    }

                    if !incomingRequests.isEmpty {
                        sectionHeader(isID ? "Permintaan Masuk" : "Incoming Requests")
                        ForEach(incomingRequests) { request in
                            let name = request.peerProfile?.effectiveDisplayName ?? request.peerId(for: currentUserId)
                            HStack(spacing: 8) {
                                avatarBadge(emoji: request.peerProfile?.avatarEmoji, fallback: name)
                                Text(name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(palette.foreground)
                                    .lineLimit(1)
                                Spacer()
                                Button(isID ? "Terima" : "Accept") {
                                    Task { await coordinator.acceptFriendRequest(request.id) }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.onAccent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(ThemePalette.charge))

                                Button(isID ? "Tolak" : "Decline") {
                                    let peerId = request.peerId(for: currentUserId)
                                    Task { await coordinator.declineOrRemoveFriendship(peerId: peerId) }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.text2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(palette.pressed))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                        }
                    }

                    if !outgoingRequests.isEmpty {
                        sectionHeader(isID ? "Permintaan Terkirim" : "Sent Requests")
                        ForEach(outgoingRequests) { request in
                            let peerId = request.peerId(for: currentUserId)
                            let name = request.peerProfile?.effectiveDisplayName ?? peerId
                            HStack(spacing: 8) {
                                avatarBadge(emoji: request.peerProfile?.avatarEmoji, fallback: name)
                                Text(name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(palette.foreground)
                                    .lineLimit(1)
                                Spacer()
                                Button(isID ? "Batal" : "Cancel") {
                                    Task { await coordinator.declineOrRemoveFriendship(peerId: peerId) }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(palette.text2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(palette.pressed))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5.5)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                        }
                    }

                    if acceptedFriends.isEmpty {
                        VStack(spacing: 4) {
                            Text(isID ? "Belum ada teman terhubung" : "No friends connected yet")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.text2)
                            Text(isID ? "Cari username di atas untuk mulai belajar bareng." : "Search a username above to add study friends.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.text3)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    } else {
                        ForEach(acceptedFriends) { friend in
                            friendRow(friend)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }

    private func friendRow(_ friend: FriendEntry) -> some View {
        let peerId = friend.peerId(for: currentUserId)
        let profile = friend.peerProfile
        let name = profile?.effectiveDisplayName ?? peerId
        let effectiveState = profile?.effectivePresence(now: displayNow) ?? .offline
        let dotColor: Color = {
            if friend.liveStudyPresence?.isStudying == true { return ThemePalette.charge }
            switch effectiveState {
            case .online: return ThemePalette.charge
            case .idle: return ThemePalette.warn
            case .dnd: return ThemePalette.danger
            case .invisible, .offline: return palette.text3
            }
        }()

        return HStack(spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                avatarBadge(emoji: profile?.avatarEmoji, fallback: name)
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)

                if let live = friend.liveStudyPresence, live.isStudying {
                    let duration = live.formattedLiveDuration(at: displayNow)
                    let label = live.label?.isEmpty == false ? "\(live.label!) · \(duration)" : (isID ? "Sedang belajar · \(duration)" : "Studying · \(duration)")
                    Text(label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ThemePalette.charge)
                        .lineLimit(1)
                } else if let activity = friend.freshActivityText(now: displayNow) {
                    Text(activity)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                } else {
                    Text(effectiveState == .offline ? (isID ? "Offline" : "Offline") : effectiveState.rawValue.capitalized)
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button {
                selectedChatPeerId = peerId
                Task { await coordinator.loadDirectMessages(peerId: peerId) }
            } label: {
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.foreground)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(palette.pressed))
            }
            .buttonStyle(.plain)
            .help(isID ? "Chat cepat" : "Quick chat")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
    }

    // MARK: - 1-on-1 Quick Chat

    private func quickChatPane(peerId: String) -> some View {
        let peerName = acceptedFriends
            .first(where: { $0.peerId(for: currentUserId) == peerId })?
            .peerProfile?.effectiveDisplayName ?? peerId
        let messages = coordinator.directMessages[peerId] ?? []

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    selectedChatPeerId = nil
                    draftMessage = ""
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(palette.raised))
                }
                .buttonStyle(.plain)

                Text(peerName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                Spacer()

                Button {
                    selectedChatPeerId = nil
                    draftMessage = ""
                    Task { await coordinator.declineOrRemoveFriendship(peerId: peerId) }
                } label: {
                    Image(systemName: "person.badge.minus")
                        .font(.system(size: 10.5))
                        .foregroundStyle(ThemePalette.danger)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(ThemePalette.danger.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help(isID ? "Hapus teman" : "Remove friend")
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if messages.isEmpty {
                        Text(isID ? "Mulai obrolan singkat..." : "Send a quick note...")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.text3)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    } else {
                        ForEach(messages) { msg in
                            let isMine = msg.senderId == currentUserId
                            HStack {
                                if isMine { Spacer(minLength: 24) }
                                Text(msg.body)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(isMine ? palette.onAccent : palette.foreground)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isMine ? palette.accent : palette.raised)
                                    )
                                if !isMine { Spacer(minLength: 24) }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 6) {
                TextField(isID ? "Tulis pesan..." : "Type a message...", text: $draftMessage)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5.5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                    .onSubmit { sendDraft(to: peerId) }

                Button {
                    sendDraft(to: peerId)
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(palette.accent))
                }
                .buttonStyle(.plain)
                .disabled(draftMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Helpers & Visibility-Scoped Timer

    private func avatarBadge(emoji: String?, fallback: String) -> some View {
        let text = (emoji?.isEmpty == false) ? emoji! : String(fallback.prefix(1)).uppercased()
        return Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(palette.foreground)
            .frame(width: 26, height: 26)
            .background(Circle().fill(palette.pressed))
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(palette.text3)
            .padding(.top, 2)
    }

    private func runSearch() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else {
            hasSearched = false
            return
        }
        hasSearched = true
        Task { await coordinator.searchUsers(query: q) }
    }

    private func sendDraft(to peerId: String) {
        let body = draftMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        draftMessage = ""
        Task { await coordinator.sendDirectMessage(to: peerId, body: body) }
    }

    private func updateDurationTimer() {
        guard isVisible, hasStudyingFriends else {
            invalidateDurationTimer()
            return
        }
        guard durationRefreshTimer == nil else { return }
        let timer = Timer(timeInterval: 30.0, repeats: true) { _ in
            Task { @MainActor in
                displayNow = Date()
            }
        }
        timer.tolerance = 3.0
        RunLoop.main.add(timer, forMode: .common)
        durationRefreshTimer = timer
    }

    private func invalidateDurationTimer() {
        durationRefreshTimer?.invalidate()
        durationRefreshTimer = nil
    }
}
