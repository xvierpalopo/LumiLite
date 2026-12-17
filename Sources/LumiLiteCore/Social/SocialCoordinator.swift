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

    public private(set) var accountMode: SocialAccountMode = .signedOut {
        didSet { if oldValue != accountMode { onAccountModeChanged?(accountMode) } }
    }
    /// People layer hook: starts/stops chat, calls and the 60 s fallback refresh with the account.
    @ObservationIgnored public var onAccountModeChanged: ((SocialAccountMode) -> Void)?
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
    /// True while the browser is open and the loopback listener on 53682 waits for Google.
    public private(set) var isAwaitingGoogle: Bool = false
    /// Last Google sign-in failure that a plain Retry can fix (port busy, timeout).
    public private(set) var googleRetryableError: SocialError?
    public private(set) var profileStatus: ProfileStatus = .unknown
    public private(set) var isSavingProfile: Bool = false
    public private(set) var profileError: String?
    /// Live `study-<gid>` presence keyed by user id (friends and group members).
    public private(set) var studyPresences: [String: FriendPresence] = [:]
    /// Latest debounced `"{name} started studying"` notification (for Gelombang 2 NotchViewModel wiring).
    public private(set) var lastStudyStartNotification: String?
    /// Fires when a friend/group member starts studying (1.5s debounce, 30m per-person cooldown).
    @ObservationIgnored public var onFriendStartedStudying: ((_ userId: String, _ message: String) -> Void)?
    /// Optional profile-name resolver (wired by PeopleCoordinator to include group-only members).
    @ObservationIgnored public var resolveDisplayName: ((String) -> String?)?
    public nonisolated static let studyStartDebounce: TimeInterval = 1.5
    public nonisolated static let studyStartCooldown: TimeInterval = 1800
    @ObservationIgnored public var studyStartDebounceInterval: TimeInterval = SocialCoordinator.studyStartDebounce
    @ObservationIgnored public var studyStartCooldownInterval: TimeInterval = SocialCoordinator.studyStartCooldown

    public enum ProfileStatus: Equatable, Sendable {
        case unknown
        case missing
        case ready
    }

    /// `.immediate` reads the stored session inside `init` (tests, in-memory stores).
    /// `.background` reads it off the main thread after launch so a Keychain prompt never blocks the UI.
    public enum SessionRestoreMode: Sendable {
        case immediate
        case background
    }

    /// Pending launch-time session read (`.background` mode); nil once done.
    private var sessionRestoreTask: Task<Void, Never>?
    private var googleSignInTask: Task<Void, Never>?
    private var realtimeRefreshTask: Task<Void, Never>?
    private var inFlightRefreshAllTask: Task<Void, Never>?
    /// Monotonic session epoch: guards background restore, bootstrap, and refresh against overwriting newer sign-in/sign-out.
    private var sessionGeneration: UInt64 = 0
    /// Monotonic leaderboard request id so slower responses never overwrite newer filter selections.
    private var leaderboardRequestGeneration: UInt64 = 0
    private var studyStartDebounceTasks: [String: Task<Void, Never>] = [:]
    private var studyStartCooldownByUser: [String: Date] = [:]
    private var hasReceivedInitialPresence: Bool = false

    public init(
        authClient: SeeLumiAuthClient = SeeLumiAuthClient(sessionStore: GatedSocialSessionStore()),
        socialClient: SeeLumiSocialClient = SeeLumiSocialClient(),
        realtimeClient: SeeLumiRealtimeClient? = nil,
        studyTracker: LocalStudyTrackerStore? = nil,
        sessionRestore: SessionRestoreMode = .immediate
    ) {
        self.authClient = authClient
        self.socialClient = socialClient
        self.realtimeClient = realtimeClient ?? SeeLumiRealtimeClient()
        self.studyTracker = studyTracker ?? LocalStudyTrackerStore()

        wireCallbacks()
        switch sessionRestore {
        case .immediate: restoreSessionIfAvailable()
        case .background: restoreSessionInBackground()
        }
    }

    public var currentUserId: String? {
        if case .signedIn(let uid, _) = accountMode { return uid }
        return nil
    }

    public var isSignedIn: Bool {
        accountMode.isSignedIn
    }

    /// Signed in but without a username yet: friends/groups stay locked until `saveProfile` succeeds.
    public var needsProfileSetup: Bool {
        isSignedIn && profileStatus == .missing
    }

    /// Lumi rule: "3–20 letters, numbers or _". Returns a user-facing problem, or nil when valid.
    public nonisolated static func usernameProblem(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count < 3 { return "Username needs at least 3 characters." }
        if name.count > 20 { return "Username can be at most 20 characters." }
        if name.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) == nil {
            return "Use only letters, numbers or _."
        }
        return nil
    }

    /// Presence meta Lumi tracks on `study-<gid>`: `{id, state, label, since, todayMin}`.
    /// `state` is studying / resting (paused) / here; details are shared only when Share study is on.
    public nonisolated static func studyPresencePayload(
        userId: String,
        activeSession: ActiveLocalStudySession?,
        shareStudy: Bool,
        todayMinutes: Int,
        timerState: StudyPresenceState? = nil
    ) -> [String: SocialJSONValue] {
        let state: String
        if let timerState {
            // Lumi `Wr`: studying (session runs) / resting (break, paused, stopwatch just stopped) / here.
            state = timerState.rawValue
        } else if let activeSession {
            state = activeSession.isPaused ? "resting" : "studying"
        } else {
            state = "here"
        }
        var payload: [String: SocialJSONValue] = [
            "id": .string(userId),
            "state": .string(state),
            "label": .string(""),
            "since": .int(0)
        ]
        if shareStudy {
            if let activeSession, state == "studying" {
                payload["label"] = .string(activeSession.label)
                payload["since"] = .int(Int(activeSession.startedAt.timeIntervalSince1970 * 1000))
            }
            payload["todayMin"] = .int(todayMinutes)
        }
        return payload
    }

    public var shareStudyEnabled: Bool {
        studyTracker.privacy.shareStudy
    }

    public var shareSsoNameEnabled: Bool {
        studyTracker.privacy.shareSsoName
    }

    public func connectRealtimeIfSignedIn() {
        if let pending = sessionRestoreTask {
            Task { [weak self] in
                await pending.value
                guard let self, self.isSignedIn else { return }
                await self.bootstrapSignedInSession()
            }
            return
        }
        guard isSignedIn else { return }
        Task { [weak self] in
            await self?.bootstrapSignedInSession()
        }
    }

    /// Waits for the launch-time session read (no-op in `.immediate` mode).
    public func waitForSessionRestore() async {
        await sessionRestoreTask?.value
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
            if SocialError.isCancellation(error) || Task.isCancelled { return }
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
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Starts (or restarts) Google sign-in. Cancellable via `cancelGoogleSignIn()`.
    public func signInWithGoogle() async {
        googleSignInTask?.cancel()
        let task = Task { @MainActor [weak self] () -> Void in
            await self?.runGoogleSignIn()
        }
        googleSignInTask = task
        await task.value
    }

    /// Stops waiting for the browser and closes the 53682 listener immediately.
    public func cancelGoogleSignIn() {
        googleSignInTask?.cancel()
        googleSignInTask = nil
    }

    private func runGoogleSignIn() async {
        isBusy = true
        isAwaitingGoogle = true
        errorMessage = nil
        statusMessage = nil
        googleRetryableError = nil
        defer {
            isBusy = false
            isAwaitingGoogle = false
        }

        do {
            let session = try await authClient.signInWithGoogle()
            isAwaitingGoogle = false
            await activateSignedInSession(session)
        } catch let err as SocialError {
            switch err {
            case .oauthCancelled:
                statusMessage = Task.isCancelled ? nil : err.localizedDescription
            case .oauthPortInUse, .oauthTimedOut:
                googleRetryableError = err
                errorMessage = err.localizedDescription
            default:
                handleSocialError(err)
            }
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Profile Onboarding

    /// Creates or edits `profiles` (upsert on id). Returns true on success.
    @discardableResult
    public func saveProfile(username: String, displayName: String) async -> Bool {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = Self.usernameProblem(name) {
            profileError = problem
            return false
        }
        guard isSignedIn else { return false }
        isSavingProfile = true
        profileError = nil
        defer { isSavingProfile = false }

        do {
            let saved = try await withFreshSession { session -> SocialProfile in
                var profile = currentProfile ?? SocialProfile(id: session.userId, presence: .online)
                profile = SocialProfile(
                    id: session.userId,
                    username: name,
                    displayName: display.isEmpty ? name : String(display.prefix(40)),
                    avatarEmoji: profile.avatarEmoji,
                    avatarColor: profile.avatarColor,
                    avatarURL: profile.avatarURL,
                    status: profile.status,
                    presence: profile.presence == .offline ? .online : profile.presence,
                    lastSeen: Date()
                )
                return try await socialClient.saveProfile(profile, accessToken: session.accessToken)
            }
            currentProfile = saved
            profileStatus = saved.username.isEmpty ? .missing : .ready
            statusMessage = "Profile saved. Friends can now find you as @\(saved.username)."
            await refreshAll()
            return true
        } catch let err as SocialError {
            profileError = Self.profileSaveMessage(for: err)
            return false
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return false }
            profileError = error.localizedDescription
            return false
        }
    }

    nonisolated static func profileSaveMessage(for error: SocialError) -> String {
        if case .serverError(let status, let code, _) = error, status == 409 || code == "23505" {
            return "That username is already taken. Try another one."
        }
        return error.localizedDescription
    }

    // MARK: - Study Presence

    /// Timer stack state (Pomodoro break → `resting`); set by the app's `FocusSessionCoordinator`.
    public var presenceStateProvider: (@MainActor () -> StudyPresenceState)?

    /// Who is studying right now for the Study page card (Lumi `I` memo): friends with a live
    /// `studying` presence plus group members that are not friends. Excludes the current user.
    public func studyingNowSummary() -> StudyingNowSummary {
        Self.studyingNowSummary(
            presences: studyPresences,
            friendIds: Set(friends.filter { $0.status == .accepted }.compactMap { entry in
                currentUserId.map { entry.peerId(for: $0) }
            }),
            currentUserId: currentUserId
        )
    }

    public nonisolated static func studyingNowSummary(
        presences: [String: FriendPresence],
        friendIds: Set<String>,
        currentUserId: String?
    ) -> StudyingNowSummary {
        let studying = presences.values.filter { $0.id != currentUserId && $0.state.lowercased() == "studying" }
        let friends = studying.filter { friendIds.contains($0.id) }
        let others = studying.filter { !friendIds.contains($0.id) }
        let faces = (friends + others).map(\.id)
        return StudyingNowSummary(faceIds: faces, friendCount: friends.count, groupOnlyCount: others.count)
    }

    /// Pushes the current timer/study state to friends on `study-<gid>` presence.
    public func publishStudyPresence() {
        guard let uid = currentUserId else {
            realtimeClient.updateStudyPresence(nil)
            return
        }
        let todayKey = SocialDateCodec.dayKey(for: Date())
        let payload = Self.studyPresencePayload(
            userId: uid,
            activeSession: studyTracker.activeSession,
            shareStudy: studyTracker.privacy.shareStudy,
            todayMinutes: studyTracker.daysByKey[todayKey]?.minutes ?? 0,
            timerState: presenceStateProvider?()
        )
        realtimeClient.updateStudyPresence(payload)
    }

    public func continueLocalOnly(reason: String = "Local Study Tracking Only mode active.") {
        sessionGeneration &+= 1
        sessionRestoreTask?.cancel()
        sessionRestoreTask = nil
        inFlightRefreshAllTask?.cancel()
        inFlightRefreshAllTask = nil
        realtimeClient.disconnect()
        accountMode = .localStudyOnly(reason: reason)
        statusMessage = reason
        errorMessage = nil
    }

    public func signOut() async {
        isBusy = true
        defer { isBusy = false }

        sessionGeneration &+= 1
        sessionRestoreTask?.cancel()
        sessionRestoreTask = nil
        cancelGoogleSignIn()
        realtimeRefreshTask?.cancel()
        realtimeRefreshTask = nil
        inFlightRefreshAllTask?.cancel()
        inFlightRefreshAllTask = nil
        cancelStudyStartNotifications()
        realtimeClient.updateStudyPresence(nil)
        realtimeClient.disconnect()
        let client = socialClient
        await authClient.signOut { userId, token in
            try? await client.markOfflineOnSignOut(userId: userId, accessToken: token)
        }

        accountMode = .signedOut
        currentProfile = nil
        profileStatus = .unknown
        profileError = nil
        friends = []
        studyPresences = [:]
        groups = []
        leaderboard = []
        directMessages = [:]
        searchResults = []
        lastStudyStartNotification = nil
        errorMessage = nil
        statusMessage = nil
    }

    // MARK: - Privacy Controls

    public func setShareStudy(_ enabled: Bool) async {
        studyTracker.setShareStudy(enabled)
        publishStudyPresence()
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
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Settings › Chat privacy › Read receipts: stored locally and synced to `user_settings.data.readReceipts`.
    public func setReadReceipts(_ enabled: Bool, sync: Bool = true) async {
        studyTracker.setReadReceipts(enabled)
        guard sync, let session = try? await authClient.validSession() else { return }
        do {
            try await socialClient.syncPrivacySettings(studyTracker.privacy, userId: session.userId, accessToken: session.accessToken)
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    public var readReceiptsEnabled: Bool { studyTracker.privacy.readReceipts }

    // MARK: - Social Data Refresh, Friends, Groups & Chat

    /// Coalesced coordinator-owned refresh: detached from view `.task` cancellation so switching
    /// tabs never aborts an in-flight token refresh or triggers false offline errors.
    public func refreshAll() async {
        guard isSignedIn else { return }
        if let existing = inFlightRefreshAllTask {
            await existing.value
            return
        }
        let gen = sessionGeneration
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performRefreshAll(expectedGeneration: gen)
        }
        inFlightRefreshAllTask = task
        await task.value
        if inFlightRefreshAllTask == task {
            inFlightRefreshAllTask = nil
        }
    }

    private func performRefreshAll(expectedGeneration gen: UInt64) async {
        guard isSignedIn, gen == sessionGeneration else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        do {
            try await withFreshSession { session in
                async let profileTask = socialClient.fetchProfile(userId: session.userId, accessToken: session.accessToken)
                async let friendsTask = socialClient.fetchFriendships(userId: session.userId, accessToken: session.accessToken)
                async let groupsTask = socialClient.fetchGroups(userId: session.userId, accessToken: session.accessToken)

                // Only a definite answer moves the gate: a failed fetch keeps the previous status.
                let fetchedProfile: SocialProfile??
                do { fetchedProfile = .some(try await profileTask) } catch { fetchedProfile = .none }
                guard gen == self.sessionGeneration, self.isSignedIn else { return }
                if case .some(let prof) = fetchedProfile {
                    self.currentProfile = prof
                    self.profileStatus = (prof?.username.isEmpty ?? true) ? .missing : .ready
                }
                let fetchedFriends = try await friendsTask
                guard gen == self.sessionGeneration, self.isSignedIn else { return }
                self.friends = mergePresences(into: fetchedFriends, presences: realtimeClient.friendPresences, userId: session.userId)
                if let fetchedGroups = try? await groupsTask {
                    guard gen == self.sessionGeneration, self.isSignedIn else { return }
                    self.groups = fetchedGroups
                    for group in fetchedGroups {
                        realtimeClient.joinStudyGroup(group.id)
                    }
                }

                await refreshLeaderboard(window: selectedLeaderboardWindow, groupId: selectedLeaderboardGroupId)
            }
            if gen == sessionGeneration && isSignedIn {
                errorMessage = nil
            }
        } catch let err as SocialError {
            guard gen == sessionGeneration else { return }
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            guard gen == sessionGeneration else { return }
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
            guard !Task.isCancelled else { return }
            searchResults = results.filter { $0.id != session.userId }
            errorMessage = nil
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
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
            errorMessage = nil
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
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
            errorMessage = nil
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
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
            errorMessage = nil
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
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
            guard !Task.isCancelled else { return }
            directMessages[peerId] = msgs
            errorMessage = nil
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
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
            errorMessage = nil
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    public func createGroup(name: String, emoji: String = "") async {
        guard isSignedIn else { return }
        do {
            let session = try await authClient.validSession()
            if let created = try await socialClient.createGroup(name: name, emoji: emoji, accessToken: session.accessToken) {
                groups.append(created)
                realtimeClient.joinStudyGroup(created.id)
            } else {
                groups = try await socialClient.fetchGroups(userId: session.userId, accessToken: session.accessToken)
            }
            errorMessage = nil
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    public func joinGroup(inviteCode: String) async {
        guard isSignedIn else { return }
        do {
            let session = try await authClient.validSession()
            try await socialClient.joinGroup(inviteCode: inviteCode, accessToken: session.accessToken)
            groups = try await socialClient.fetchGroups(userId: session.userId, accessToken: session.accessToken)
            errorMessage = nil
        } catch let err as SocialError {
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            errorMessage = error.localizedDescription
        }
    }

    public func refreshLeaderboard(window: LeaderboardWindow? = nil, groupId: String? = nil) async {
        if let window { selectedLeaderboardWindow = window }
        selectedLeaderboardGroupId = groupId

        guard isSignedIn else { return }
        leaderboardRequestGeneration &+= 1
        let reqGen = leaderboardRequestGeneration
        let sessGen = sessionGeneration
        let requestedWindow = selectedLeaderboardWindow
        let requestedGroupId = selectedLeaderboardGroupId

        do {
            let session = try await authClient.validSession()
            guard !Task.isCancelled, reqGen == leaderboardRequestGeneration, sessGen == sessionGeneration, isSignedIn else { return }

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

            let acceptedFriends = friends.filter { $0.status == .accepted }
            for friend in acceptedFriends {
                let pid = friend.peerId(for: session.userId)
                if let prof = friend.peerProfile {
                    profilesById[pid] = prof
                }
            }

            let participantIds: [String]
            if let requestedGroupId, let group = groups.first(where: { $0.id == requestedGroupId && !$0.pendingInvite }) {
                participantIds = Array(Set(group.memberIds + [session.userId]))
            } else {
                if requestedGroupId != nil {
                    selectedLeaderboardGroupId = nil
                }
                participantIds = Array(Set(acceptedFriends.map { $0.peerId(for: session.userId) } + [session.userId]))
            }

            let missingProfileIds = participantIds.filter { profilesById[$0] == nil }
            if !missingProfileIds.isEmpty,
               let fetchedProfiles = try? await socialClient.fetchProfiles(ids: missingProfileIds, accessToken: session.accessToken) {
                for (id, profile) in fetchedProfiles {
                    profilesById[id] = profile
                }
            }

            guard !Task.isCancelled, reqGen == leaderboardRequestGeneration, sessGen == sessionGeneration, isSignedIn else { return }
            let computed = try await socialClient.fetchLeaderboard(
                window: requestedWindow,
                userIds: participantIds,
                profiles: profilesById,
                currentUserId: session.userId,
                accessToken: session.accessToken
            )
            guard !Task.isCancelled, reqGen == leaderboardRequestGeneration, sessGen == sessionGeneration, isSignedIn else { return }
            leaderboard = computed
            errorMessage = nil
        } catch let err as SocialError {
            guard !Task.isCancelled, reqGen == leaderboardRequestGeneration, sessGen == sessionGeneration else { return }
            handleSocialError(err)
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            guard reqGen == leaderboardRequestGeneration, sessGen == sessionGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Private Wiring

    private func wireCallbacks() {
        let client = socialClient
        let auth = authClient

        auth.onSessionRefreshed = { [weak self] refreshed in
            Task { @MainActor [weak self] in
                guard let self, self.isSignedIn, self.currentUserId == refreshed.userId else { return }
                self.realtimeClient.updateAccessToken(refreshed)
            }
        }

        realtimeClient.onTokenRefreshNeeded = { [weak self] in
            guard let self, self.isSignedIn else { return nil }
            let gen = self.sessionGeneration
            do {
                let refreshed = try await auth.refreshSession()
                guard gen == self.sessionGeneration, self.isSignedIn else { return nil }
                return refreshed
            } catch {
                return nil
            }
        }

        realtimeClient.onLastSeenTick = { userId, token in
            try? await client.updateLastSeen(userId: userId, date: Date(), accessToken: token)
        }

        // postgres_changes on friendships/activity/profiles/messages/groups → one debounced refetch.
        realtimeClient.onRealtimeEvent = { [weak self] frame in
            guard frame.event == "postgres_changes", let self else { return }
            self.realtimeRefreshTask?.cancel()
            self.realtimeRefreshTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self, self.isSignedIn else { return }
                await self.refreshAll()
            }
        }

        realtimeClient.onPresenceUpdated = { [weak self] presences in
            guard let self else { return }
            let previous = self.studyPresences
            self.studyPresences = presences
            self.evaluateStudyStartNotifications(previous: previous, current: presences)
            guard let uid = self.currentUserId else { return }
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

    private func cancelStudyStartNotifications() {
        for task in studyStartDebounceTasks.values {
            task.cancel()
        }
        studyStartDebounceTasks.removeAll()
        studyStartCooldownByUser.removeAll()
        hasReceivedInitialPresence = false
    }

    private func evaluateStudyStartNotifications(
        previous: [String: FriendPresence],
        current: [String: FriendPresence]
    ) {
        let me = currentUserId
        if !hasReceivedInitialPresence {
            hasReceivedInitialPresence = true
            return
        }
        for (uid, presence) in current {
            guard uid != me else { continue }
            let wasStudying = previous[uid]?.state.lowercased() == "studying"
            let isStudying = presence.state.lowercased() == "studying"
            if isStudying && !wasStudying {
                scheduleStudyStartNotification(for: uid)
            } else if !isStudying {
                studyStartDebounceTasks.removeValue(forKey: uid)?.cancel()
            }
        }
        for uid in previous.keys where current[uid] == nil {
            studyStartDebounceTasks.removeValue(forKey: uid)?.cancel()
        }
    }

    private func scheduleStudyStartNotification(for userId: String) {
        studyStartDebounceTasks[userId]?.cancel()
        let debounce = studyStartDebounceInterval
        let cooldown = studyStartCooldownInterval
        let gen = sessionGeneration
        studyStartDebounceTasks[userId] = Task { @MainActor [weak self] in
            let nanos = UInt64(max(0, debounce) * 1_000_000_000)
            if nanos > 0 {
                try? await Task.sleep(nanoseconds: nanos)
            }
            guard !Task.isCancelled, let self, gen == self.sessionGeneration, self.isSignedIn else { return }
            self.studyStartDebounceTasks.removeValue(forKey: userId)
            guard self.studyPresences[userId]?.state.lowercased() == "studying" else { return }
            let now = Date()
            if let last = self.studyStartCooldownByUser[userId], now.timeIntervalSince(last) < cooldown {
                return
            }
            self.studyStartCooldownByUser[userId] = now
            let name = self.displayNameForNotification(userId)
            let message = "\(name) started studying"
            self.lastStudyStartNotification = message
            self.onFriendStartedStudying?(userId, message)
        }
    }

    private func displayNameForNotification(_ userId: String) -> String {
        if let resolved = resolveDisplayName?(userId), !resolved.isEmpty {
            return resolved
        }
        if let me = currentUserId,
           let friend = friends.first(where: { $0.peerId(for: me) == userId }),
           let prof = friend.peerProfile {
            return prof.effectiveDisplayName
        }
        return "Someone"
    }

    private func restoreSessionIfAvailable() {
        guard let session = authClient.loadStoredSession() else {
            accountMode = .signedOut
            return
        }
        accountMode = .signedIn(userId: session.userId, email: session.email)
    }

    private func restoreSessionInBackground() {
        let auth = authClient
        let gen = sessionGeneration
        sessionRestoreTask = Task { [weak self] in
            let session = await Task.detached(priority: .userInitiated) { auth.loadStoredSession() }.value
            guard let self else { return }
            self.sessionRestoreTask = nil
            // A sign-in or sign-out that happened while we waited wins over the stored session.
            guard !Task.isCancelled, gen == self.sessionGeneration, case .signedOut = self.accountMode, let session else { return }
            self.accountMode = .signedIn(userId: session.userId, email: session.email)
        }
    }

    private func bootstrapSignedInSession() async {
        let gen = sessionGeneration
        do {
            let session = try await authClient.validSession()
            guard gen == sessionGeneration, isSignedIn else { return }
            realtimeClient.connect(session: session, studyGroupIds: groups.map(\.id))
            publishStudyPresence()
            await refreshAll()
        } catch let err as SocialError {
            guard gen == sessionGeneration else { return }
            switch err {
            case .unauthorized, .invalidCredentials:
                realtimeClient.disconnect()
                accountMode = .signedOut
            default:
                handleSocialError(err)
            }
        } catch {
            if SocialError.isCancellation(error) || Task.isCancelled { return }
            guard gen == sessionGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func withFreshSession<T>(_ operation: (SocialSession) async throws -> T) async throws -> T {
        let gen = sessionGeneration
        let session = try await authClient.validSession()
        do {
            return try await operation(session)
        } catch let err as SocialError {
            if case .unauthorized = err {
                do {
                    let refreshed = try await authClient.refreshSession(force: true)
                    guard gen == sessionGeneration else {
                        throw SocialError.unauthorized("Session changed.")
                    }
                    realtimeClient.updateAccessToken(refreshed)
                    return try await operation(refreshed)
                } catch let refreshErr as SocialError {
                    if gen == sessionGeneration {
                        if case .unauthorized = refreshErr {
                            realtimeClient.disconnect()
                            accountMode = .signedOut
                        } else if case .invalidCredentials = refreshErr {
                            realtimeClient.disconnect()
                            accountMode = .signedOut
                        }
                    }
                    throw refreshErr
                }
            }
            throw err
        }
    }

    private func activateSignedInSession(_ session: SocialSession) async {
        sessionGeneration &+= 1
        sessionRestoreTask?.cancel()
        sessionRestoreTask = nil
        inFlightRefreshAllTask?.cancel()
        inFlightRefreshAllTask = nil
        cancelStudyStartNotifications()
        accountMode = .signedIn(userId: session.userId, email: session.email)
        errorMessage = nil
        statusMessage = nil
        googleRetryableError = nil
        realtimeClient.connect(session: session, studyGroupIds: groups.map(\.id))
        publishStudyPresence()
        await refreshAll()
    }

    private func handleSocialError(_ error: SocialError) {
        // Only fall back to Local Study Tracking Only when not already signed in (e.g., offline or
        // server-rejected during initial sign-in). Transient network/5xx errors while signed in must
        // NEVER log the user out or tear down realtime/People state.
        if error.shouldFallbackToLocalOnly && !isSignedIn {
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
