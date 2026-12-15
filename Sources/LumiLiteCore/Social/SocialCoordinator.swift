import Foundation
import Observation

/// Unified `@Observable` facade coordinating Auth, PostgREST Social, Phoenix Realtime, and Local Study Tracking.
/// Safe to inject directly into standalone SwiftUI views without touching shared app state.
@MainActor
@Observable
public final class SocialCoordinator {
    public let authClient: SeeLumiAuthClient
    public let socialClient: SeeLumiSocialClient
    public let realtimeClient: SeeLumiRealtimeClient
    public let studyTracker: LocalStudyTrackerStore

    public private(set) var accountMode: SocialAccountMode = .signedOut
    public private(set) var currentProfile: SocialProfile?
    public private(set) var friends: [FriendEntry] = []
    public private(set) var groups: [StudyGroup] = []
    public private(set) var searchResults: [SocialProfile] = []
    public private(set) var selectedLeaderboardWindow: LeaderboardWindow = .week
    public private(set) var selectedLeaderboardGroupId: String? = nil
    public private(set) var leaderboard: [LeaderboardEntry] = []
    public private(set) var directMessages: [String: [ChatMessage]] = [:]
    public private(set) var isBusy: Bool = false
    public private(set) var statusMessage: String?
    public private(set) var errorMessage: String?

    public init(
        authClient: SeeLumiAuthClient = SeeLumiAuthClient(),
        socialClient: SeeLumiSocialClient = SeeLumiSocialClient(),
        realtimeClient: SeeLumiRealtimeClient? = nil,
        studyTracker: LocalStudyTrackerStore? = nil
    ) {
        self.authClient = authClient
        self.socialClient = socialClient
        self.realtimeClient = realtimeClient ?? SeeLumiRealtimeClient()
        self.studyTracker = studyTracker ?? LocalStudyTrackerStore()

        wireCallbacks()
        restoreSessionIfAvailable()
    }

    public var currentUserId: String? {
        if case .signedIn(let uid, _) = accountMode { return uid }
        return nil
    }

    public var isSignedIn: Bool {
        accountMode.isSignedIn
    }

    public var shareStudyEnabled: Bool {
        studyTracker.privacy.shareStudy
    }

    public var shareSsoNameEnabled: Bool {
        studyTracker.privacy.shareSsoName
    }

    public func connectRealtimeIfSignedIn() {
        guard isSignedIn else { return }
        Task { [weak self] in
            await self?.bootstrapSignedInSession()
        }
    }

    public func clearNotice() {
        errorMessage = nil
        statusMessage = nil
    }

    // MARK: - Authentication & Fallback

    public func signInWithEmail(email: String, password: String) async {
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }

        do {
            let session = try await authClient.signInWithPassword(email: email, password: password)
            await activateSignedInSession(session)
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func signUpWithEmail(email: String, password: String) async {
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }

        do {
            let result = try await authClient.signUp(email: email, password: password)
            switch result {
            case .authenticated(let session):
                await activateSignedInSession(session)
            case .confirmationRequired(let addr):
                statusMessage = "Confirmation email sent to \(addr)."
            }
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func signInWithGoogle() async {
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }

        do {
            let session = try await authClient.signInWithGoogle()
            await activateSignedInSession(session)
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func continueLocalOnly(reason: String = "Local Study Tracking Only mode active.") {
        realtimeClient.disconnect()
        accountMode = .localStudyOnly(reason: reason)
        statusMessage = reason
        errorMessage = nil
    }

    public func signOut() async {
        isBusy = true
        defer { isBusy = false }

        realtimeClient.disconnect()
        let client = socialClient
        await authClient.signOut { userId, token in
            try? await client.markOfflineOnSignOut(userId: userId, accessToken: token)
        }

        accountMode = .signedOut
        currentProfile = nil
        friends = []
        groups = []
        leaderboard = []
        directMessages = [:]
        searchResults = []
        errorMessage = nil
        statusMessage = nil
    }

    // MARK: - Privacy Controls

    public func setShareStudy(_ enabled: Bool) async {
        studyTracker.setShareStudy(enabled)
        guard let session = try? await authClient.validSession() else { return }
        do {
            try await socialClient.syncPrivacySettings(
                studyTracker.privacy,
                userId: session.userId,
                accessToken: session.accessToken
            )
            if enabled {
                let todayKey = SocialDateCodec.dayKey(for: Date())
                if let todayRecord = studyTracker.daysByKey[todayKey], todayRecord.minutes > 0 {
                    let remoteRecord = StudyDayRecord(
                        userId: session.userId,
                        day: todayRecord.day,
                        minutes: todayRecord.minutes,
                        subjects: todayRecord.subjects
                    )
                    _ = try await socialClient.upsertStudyDay(
                        remoteRecord,
                        shareStudy: true,
                        accessToken: session.accessToken
                    )
                }
            }
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Social Data Refresh, Friends, Groups & Chat

    public func refreshAll() async {
        guard isSignedIn else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            try await withFreshSession { session in
                async let profileTask = socialClient.fetchProfile(userId: session.userId, accessToken: session.accessToken)
                async let friendsTask = socialClient.fetchFriendships(userId: session.userId, accessToken: session.accessToken)
                async let groupsTask = socialClient.fetchGroups(userId: session.userId, accessToken: session.accessToken)

                if let prof = try? await profileTask {
                    self.currentProfile = prof
                }
                let fetchedFriends = try await friendsTask
                self.friends = mergePresences(into: fetchedFriends, presences: realtimeClient.friendPresences, userId: session.userId)
                if let fetchedGroups = try? await groupsTask {
                    self.groups = fetchedGroups
                }

                await refreshLeaderboard(window: selectedLeaderboardWindow, groupId: selectedLeaderboardGroupId)
            }
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func searchUsers(query: String) async {
        guard isSignedIn else { return }
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2 else {
            searchResults = []
            return
        }
        do {
            let session = try await authClient.validSession()
            let results = try await socialClient.searchProfiles(query: cleaned, accessToken: session.accessToken)
            searchResults = results.filter { $0.id != session.userId }
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func sendFriendRequest(to targetUserId: String) async {
        guard isSignedIn else { return }
        do {
            let matchedProfile = searchResults.first(where: { $0.id == targetUserId })
            var entry = try await withFreshSession { session in
                try await socialClient.sendFriendRequest(
                    from: session.userId,
                    to: targetUserId,
                    accessToken: session.accessToken
                )
            }
            if entry.peerProfile == nil {
                entry.peerProfile = matchedProfile
            }
            if !friends.contains(where: { $0.id == entry.id }) {
                friends.append(entry)
            }
            searchResults.removeAll { $0.id == targetUserId }
            statusMessage = "Friend request sent."
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func declineOrRemoveFriendship(peerId: String) async {
        guard isSignedIn else { return }
        do {
            let uid = try await withFreshSession { session -> String in
                try await socialClient.removeFriendship(
                    userId: session.userId,
                    peerId: peerId,
                    accessToken: session.accessToken
                )
                return session.userId
            }
            friends.removeAll { $0.peerId(for: uid) == peerId }
            directMessages.removeValue(forKey: peerId)
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func acceptFriendRequest(_ friendshipId: String) async {
        guard isSignedIn else { return }
        do {
            let session = try await authClient.validSession()
            try await socialClient.acceptFriendRequest(friendshipId: friendshipId, accessToken: session.accessToken)
            if let idx = friends.firstIndex(where: { $0.id == friendshipId }) {
                friends[idx].status = .accepted
            }
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func loadDirectMessages(peerId: String) async {
        guard isSignedIn else { return }
        do {
            let session = try await authClient.validSession()
            let msgs = try await socialClient.fetchDirectMessages(
                userId: session.userId,
                peerId: peerId,
                accessToken: session.accessToken
            )
            directMessages[peerId] = msgs
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func sendDirectMessage(to peerId: String, body: String) async {
        let cleaned = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSignedIn, !cleaned.isEmpty else { return }
        do {
            let session = try await authClient.validSession()
            let sent = try await socialClient.sendDirectMessage(
                from: session.userId,
                to: peerId,
                body: cleaned,
                accessToken: session.accessToken
            )
            directMessages[peerId, default: []].append(sent)
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func createGroup(name: String, emoji: String = "📚") async {
        guard isSignedIn else { return }
        do {
            let session = try await authClient.validSession()
            if let created = try await socialClient.createGroup(name: name, emoji: emoji, accessToken: session.accessToken) {
                groups.append(created)
                realtimeClient.joinStudyGroup(created.id)
            } else {
                groups = try await socialClient.fetchGroups(userId: session.userId, accessToken: session.accessToken)
            }
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func joinGroup(inviteCode: String) async {
        guard isSignedIn else { return }
        do {
            let session = try await authClient.validSession()
            try await socialClient.joinGroup(inviteCode: inviteCode, accessToken: session.accessToken)
            groups = try await socialClient.fetchGroups(userId: session.userId, accessToken: session.accessToken)
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func refreshLeaderboard(window: LeaderboardWindow? = nil, groupId: String? = nil) async {
        if let window { selectedLeaderboardWindow = window }
        selectedLeaderboardGroupId = groupId

        guard isSignedIn else { return }
        do {
            let session = try await authClient.validSession()
            var profilesById: [String: SocialProfile] = [:]
            if let currentProfile {
                profilesById[session.userId] = currentProfile
            } else {
                profilesById[session.userId] = SocialProfile(
                    id: session.userId,
                    username: session.email ?? "you",
                    displayName: "You"
                )
            }

            let participantIds: [String]
            if let groupId, let group = groups.first(where: { $0.id == groupId }) {
                participantIds = Array(Set(group.memberIds + [session.userId]))
            } else {
                let acceptedFriends = friends.filter { $0.status == .accepted }
                for friend in acceptedFriends {
                    let pid = friend.peerId(for: session.userId)
                    if let prof = friend.peerProfile {
                        profilesById[pid] = prof
                    }
                }
                participantIds = Array(Set(acceptedFriends.map { $0.peerId(for: session.userId) } + [session.userId]))
            }

            leaderboard = try await socialClient.fetchLeaderboard(
                window: selectedLeaderboardWindow,
                userIds: participantIds,
                profiles: profilesById,
                currentUserId: session.userId,
                accessToken: session.accessToken
            )
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Private Wiring

    private func wireCallbacks() {
        let client = socialClient
        let auth = authClient

        auth.onSessionRefreshed = { [weak self] refreshed in
            Task { @MainActor [weak self] in
                self?.realtimeClient.updateAccessToken(refreshed)
            }
        }

        realtimeClient.onLastSeenTick = { userId, token in
            try? await client.updateLastSeen(userId: userId, date: Date(), accessToken: token)
        }

        realtimeClient.onPresenceUpdated = { [weak self] presences in
            guard let self, let uid = self.currentUserId else { return }
            self.friends = self.mergePresences(into: self.friends, presences: presences, userId: uid)
        }

        studyTracker.onStudySyncTransition = { [weak self] _, localDayRecord, finishedSession in
            guard let self else { return }
            let isAllowed = await MainActor.run { self.studyTracker.privacy.shareStudy && self.accountMode.isSignedIn }
            guard isAllowed else { return }

            do {
                let session = try await auth.validSession()
                let remoteRecord = StudyDayRecord(
                    userId: session.userId,
                    day: localDayRecord.day,
                    minutes: localDayRecord.minutes,
                    subjects: localDayRecord.subjects
                )
                _ = try await client.upsertStudyDay(
                    remoteRecord,
                    shareStudy: true,
                    accessToken: session.accessToken
                )
                if let finishedSession, finishedSession.minutes >= 1 {
                    let remoteSession = StudySessionRecord(
                        id: finishedSession.id,
                        userId: session.userId,
                        mode: finishedSession.mode,
                        label: finishedSession.label,
                        startedAt: finishedSession.startedAt,
                        endedAt: finishedSession.endedAt,
                        minutes: finishedSession.minutes,
                        together: finishedSession.together,
                        groupId: finishedSession.groupId,
                        note: finishedSession.note
                    )
                    _ = try await client.insertStudySession(
                        remoteSession,
                        shareStudy: true,
                        accessToken: session.accessToken
                    )
                }
            } catch let err as SocialError {
                await MainActor.run {
                    self.handleSocialError(err)
                }
            } catch {
                // Keep local study tracking uninterrupted
            }
        }
    }

    private func restoreSessionIfAvailable() {
        guard let session = authClient.loadStoredSession() else {
            accountMode = .signedOut
            return
        }
        accountMode = .signedIn(userId: session.userId, email: session.email)
    }

    private func bootstrapSignedInSession() async {
        do {
            let session = try await authClient.validSession()
            realtimeClient.connect(session: session, studyGroupIds: groups.map(\.id))
            await refreshAll()
        } catch let err as SocialError {
            switch err {
            case .unauthorized, .invalidCredentials:
                realtimeClient.disconnect()
                accountMode = .signedOut
            default:
                handleSocialError(err)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func withFreshSession<T>(_ operation: (SocialSession) async throws -> T) async throws -> T {
        let session = try await authClient.validSession()
        do {
            return try await operation(session)
        } catch let err as SocialError {
            if case .unauthorized = err {
                do {
                    let refreshed = try await authClient.refreshSession()
                    realtimeClient.updateAccessToken(refreshed)
                    return try await operation(refreshed)
                } catch let refreshErr as SocialError {
                    if case .unauthorized = refreshErr {
                        realtimeClient.disconnect()
                        accountMode = .signedOut
                    } else if case .invalidCredentials = refreshErr {
                        realtimeClient.disconnect()
                        accountMode = .signedOut
                    }
                    throw refreshErr
                }
            }
            throw err
        }
    }

    private func activateSignedInSession(_ session: SocialSession) async {
        accountMode = .signedIn(userId: session.userId, email: session.email)
        errorMessage = nil
        statusMessage = nil
        realtimeClient.connect(session: session, studyGroupIds: groups.map(\.id))
        await refreshAll()
    }

    private func handleSocialError(_ error: SocialError) {
        if error.shouldFallbackToLocalOnly {
            realtimeClient.disconnect()
            let reason = error.localizedDescription
            accountMode = .localStudyOnly(reason: reason)
            statusMessage = reason
            errorMessage = nil
        } else {
            errorMessage = error.localizedDescription
        }
    }

    private func mergePresences(
        into entries: [FriendEntry],
        presences: [String: FriendPresence],
        userId: String
    ) -> [FriendEntry] {
        entries.map { entry in
            var copy = entry
            let peerId = entry.peerId(for: userId)
            copy.liveStudyPresence = presences[peerId]
            return copy
        }
    }
}
