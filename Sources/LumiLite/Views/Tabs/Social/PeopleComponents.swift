import AppKit
import LumiLiteCore
import SwiftUI

// MARK: - Small building blocks

struct PeopleStyle {
    let palette: ThemePalette
    let isID: Bool

    func t(_ en: String, _ id: String) -> String { isID ? id : en }
}

struct PeopleField: View {
    let palette: ThemePalette
    var prefix: String? = nil
    let placeholder: String
    @Binding var text: String
    var onSubmit: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 3) {
            if let prefix {
                Text(prefix).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.text3)
            }
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(palette.foreground)
                .onSubmit { onSubmit?() }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
    }
}

struct PeopleButton: View {
    enum Kind { case primary, secondary, danger }
    let palette: ThemePalette
    let title: String
    var icon: String? = nil
    var kind: Kind = .secondary
    var busy = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if busy { ProgressView().controlSize(.mini) }
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)) }
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(kind == .primary ? palette.onAccent : (kind == .danger ? palette.dangerColor : palette.foreground))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(kind == .primary ? palette.accent : (kind == .danger ? ThemePalette.danger.opacity(0.14) : palette.raised)))
        }
        .buttonStyle(.plain)
        .disabled(disabled || busy)
        .opacity(disabled ? 0.5 : 1)
    }
}

struct PeopleIconButton: View {
    let palette: ThemePalette
    let icon: String
    let help: String
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint ?? palette.foreground)
                .frame(width: 24, height: 24)
                .background(Circle().fill((tint ?? palette.foreground).opacity(0.1)))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct PeopleSection<Content: View>: View {
    let palette: ThemePalette
    let title: String
    var trailing: AnyView? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title.uppercased())
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(palette.text3)
                Spacer()
                trailing
            }
            content
        }
    }
}

struct PeopleBanner: View {
    let text: String
    let tint: Color
    var onClose: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let onClose {
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(tint)
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.13)))
    }
}

// MARK: - Avatar & presence

private final class AvatarImageCache: @unchecked Sendable {
    static let shared = AvatarImageCache()
    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 128
        return c
    }()

    func image(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: NSImage, for key: String) {
        cache.setObject(image, forKey: key as NSString)
    }

    static func decodeDataURLBytes(_ url: String) -> Data? {
        guard url.hasPrefix("data:image/"),
              let comma = url.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(url[url.index(after: comma)...]))
    }
}

/// Lumi `XL`: data-URL picture, else emoji on the profile colour, else initial.
struct PeopleAvatar: View {
    let profile: SocialProfile?
    var size: CGFloat = 28
    var presence: SocialPresenceState? = nil
    var speaking = false

    @State private var decodedImage: NSImage?
    @State private var decodedKey: String?

    private var avatarKey: String? {
        guard let url = profile?.avatarURL?.absoluteString, url.hasPrefix("data:image/") else { return nil }
        return url
    }

    private var displayImage: NSImage? {
        guard let key = avatarKey else { return nil }
        if decodedKey == key, let decodedImage { return decodedImage }
        return AvatarImageCache.shared.image(for: key)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image = displayImage {
                    Image(nsImage: image).resizable().scaledToFill()
                } else if let emoji = profile?.avatarEmoji, !emoji.isEmpty {
                    Text(emoji).font(.system(size: size * 0.55))
                } else {
                    Text(String((profile?.effectiveDisplayName ?? "?").prefix(1)).uppercased())
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .background(Circle().fill(Color(hex: profile?.avatarColor ?? "#60a5fa").opacity(0.85)))
            .clipShape(Circle())
            .overlay(Circle().stroke(ThemePalette.charge, lineWidth: speaking ? 2 : 0))

            if let presence {
                PresenceDot(state: presence).offset(x: 1, y: 1)
            }
        }
        .task(id: avatarKey) {
            guard let key = avatarKey else {
                decodedImage = nil
                decodedKey = nil
                return
            }
            if let cached = AvatarImageCache.shared.image(for: key) {
                decodedImage = cached
                decodedKey = key
                return
            }
            let data = await Task.detached(priority: .utility) {
                AvatarImageCache.decodeDataURLBytes(key)
            }.value
            guard !Task.isCancelled else { return }
            if let data, let image = NSImage(data: data) {
                AvatarImageCache.shared.store(image, for: key)
                decodedImage = image
                decodedKey = key
            }
        }
    }
}

/// Lumi `uQ` colours: online green, idle amber, dnd rose, invisible/offline grey.
struct PresenceDot: View {
    let state: SocialPresenceState
    var size: CGFloat = 8

    static func color(_ s: SocialPresenceState) -> Color {
        switch s {
        case .online: return Color(hex: "#34d399")
        case .idle: return Color(hex: "#fbbf24")
        case .dnd: return Color(hex: "#fb7185")
        case .invisible, .offline: return Color(hex: "#9ca3af")
        }
    }

    var body: some View {
        Circle().fill(Self.color(state)).frame(width: size, height: size)
            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
    }
}

enum PeopleText {
    static func availability(_ s: SocialPresenceState, isID: Bool) -> String {
        switch s {
        case .online: return isID ? "Tersedia" : "Available"
        case .idle: return isID ? "Pergi" : "Away"
        case .dnd: return "Focus"
        case .invisible: return isID ? "Tersembunyi" : "Hidden"
        case .offline: return "Offline"
        }
    }

    static func minutes(_ m: Int) -> String {
        m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }

    static func since(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        return minutes(max(0, Int(now.timeIntervalSince(date) / 60)))
    }

    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "d MMM HH:mm"
        return f.string(from: date)
    }
}

/// studying / resting / here / offline line for a person (Lumi study presence + profile presence).
struct StudyStatusLine: View {
    let palette: ThemePalette
    let isID: Bool
    let presence: FriendPresence?
    let profileState: SocialPresenceState
    var activity: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            let (label, color) = resolve()
            Circle().fill(color).frame(width: 5, height: 5)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
        }
    }

    private func resolve() -> (String, Color) {
        if let p = presence {
            switch p.state.lowercased() {
            case "studying":
                var s = isID ? "Belajar" : "Studying"
                if let label = p.label, !label.isEmpty { s += " · \(label)" }
                if p.startedAt != nil { s += " · \(PeopleText.since(p.startedAt))" }
                return (s, ThemePalette.charge)
            case "resting":
                return (isID ? "Istirahat" : "Resting", ThemePalette.warn)
            default:
                return (isID ? "Ada di sini" : "Here", ThemePalette.info)
            }
        }
        if let activity, !activity.isEmpty, profileState != .offline { return (activity, palette.text2) }
        return (PeopleText.availability(profileState, isID: isID), PresenceDot.color(profileState))
    }
}

struct ConnectionPill: View {
    let social: SocialCoordinator
    let palette: ThemePalette
    let isID: Bool

    var body: some View {
        let (color, label): (Color, String) = {
            switch social.accountMode {
            case .signedIn:
                switch social.realtimeClient.connectionState {
                case .connected: return (ThemePalette.charge, "Live")
                case .connecting: return (ThemePalette.warn, isID ? "Menyambung" : "Connecting")
                case .reconnecting: return (ThemePalette.warn, isID ? "Menyambung ulang" : "Reconnecting")
                case .pausedForSleep: return (palette.text3, isID ? "Jeda" : "Paused")
                case .disconnected: return (palette.text3, isID ? "Terputus" : "Disconnected")
                case .error: return (ThemePalette.danger, isID ? "Galat" : "Error")
                }
            case .localStudyOnly: return (ThemePalette.warn, isID ? "Lokal saja" : "Local only")
            case .signedOut: return (palette.text3, isID ? "Belum masuk" : "Signed out")
            }
        }()
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(palette.text2).lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(palette.raised))
    }
}

// MARK: - Page shell (header, banners, gates, chat overlay)

/// One People page. Handles the shared states: signed out → sign-in, no username → "Make your account",
/// loading/errors as banners, and an open conversation as a full-page chat thread.
struct PeoplePageView<Content: View>: View {
    let page: LumiPage
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette
    var allowsSignedOut = false
    @ViewBuilder let content: () -> Content

    private var people: PeopleCoordinator { viewModel.peopleCoordinator }
    private var social: SocialCoordinator { viewModel.socialCoordinator }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if let err = people.errorText ?? (social.isSignedIn ? social.errorMessage : nil) {
                PeopleBanner(text: err, tint: palette.dangerColor) { people.clearNotices(); social.clearNotice() }
            } else if let info = people.notice ?? (social.isSignedIn ? social.statusMessage : nil) {
                PeopleBanner(text: info, tint: palette.infoColor) { people.clearNotices(); social.clearNotice() }
            }
            Group {
                if !social.isSignedIn && !allowsSignedOut {
                    PeopleAuthGate(social: social, palette: palette, isID: isID, onLocal: { viewModel.selectPage(.study) })
                } else if social.needsProfileSetup && page != .profile {
                    ProfileSetupView(people: people, palette: palette, isID: isID, isEditing: false)
                } else if let conv = people.openConversation, page == .friends || page == .groups {
                    ChatThreadView(people: people, ref: conv, palette: palette, isID: isID, settings: viewModel.settings)
                } else {
                    content()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 7) {
            Text(page.title(language: viewModel.settings.language))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(palette.foreground)
            ConnectionPill(social: social, palette: palette, isID: isID)
            if let handle = social.currentProfile?.username, !handle.isEmpty {
                Button { viewModel.selectPage(.profile) } label: {
                    Text("@\(handle)").font(.system(size: 10, weight: .medium)).foregroundStyle(palette.text3).lineLimit(1)
                }
                .buttonStyle(.plain)
                .help(isID ? "Buka profil" : "Open Profile")
            }
            Spacer(minLength: 4)
            if social.isSignedIn {
                if social.isBusy || people.isLoadingThread {
                    ProgressView().controlSize(.mini).frame(width: 22, height: 22)
                } else {
                    PeopleIconButton(palette: palette, icon: "arrow.clockwise", help: isID ? "Muat ulang" : "Refresh") {
                        Task {
                            await social.refreshAll()
                            await people.refreshInbox()
                            await people.refreshGroups()
                        }
                    }
                }
            }
        }
    }
}

/// Signed-out state: Google (loopback 53682), email/password, or keep studying locally.
struct PeopleAuthGate: View {
    @Bindable var social: SocialCoordinator
    let palette: ThemePalette
    let isID: Bool
    var onLocal: () -> Void

    @State private var signUp = false
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                Text(isID ? "Teman, pesan, dan aktivitas yang dibagikan butuh akun." : "Friends, messages and shared activity need an account.")
                    .font(.system(size: 11)).foregroundStyle(palette.text2)
                if case .localStudyOnly(let reason) = social.accountMode {
                    PeopleBanner(text: reason, tint: palette.warnColor)
                }
                PeopleButton(palette: palette, title: social.googleRetryableError != nil ? (isID ? "Coba lagi" : "Retry") : (isID ? "Lanjut dengan Google" : "Continue with Google"),
                             icon: "globe", kind: .primary, busy: social.isAwaitingGoogle, disabled: social.isBusy && !social.isAwaitingGoogle) {
                    Task { await social.signInWithGoogle() }
                }
                if social.isAwaitingGoogle {
                    HStack {
                        Text(isID ? "Selesaikan login di browser (maks. 5 menit)…" : "Finish signing in in your browser (up to 5 min)…")
                            .font(.system(size: 10.5)).foregroundStyle(palette.text2)
                        Spacer()
                        Button(isID ? "Batal" : "Cancel") { social.cancelGoogleSignIn() }
                            .buttonStyle(.plain).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(palette.dangerColor)
                    }
                }
                HStack(spacing: 4) {
                    Text(isID ? "atau email" : "or email").font(.system(size: 10)).foregroundStyle(palette.text3)
                    Spacer()
                    Picker("", selection: $signUp) {
                        Text(isID ? "Masuk" : "Sign in").tag(false)
                        Text(isID ? "Buat akun" : "Create account").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                }
                PeopleField(palette: palette, placeholder: "Email", text: $email)
                SecureField(isID ? "Kata sandi (6+)" : "Password (6+)", text: $password)
                    .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(palette.foreground)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                    .onSubmit(submit)
                HStack {
                    PeopleButton(palette: palette, title: signUp ? (isID ? "Buat akun" : "Create account") : (isID ? "Masuk" : "Sign in"),
                                 busy: social.isBusy && !social.isAwaitingGoogle,
                                 disabled: email.trimmingCharacters(in: .whitespaces).isEmpty || password.count < 6, action: submit)
                    Spacer()
                    Button(isID ? "Lanjut belajar lokal →" : "Keep studying locally →", action: onLocal)
                        .buttonStyle(.plain).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(palette.legibleAccent)
                }
                if let err = social.errorMessage { PeopleBanner(text: err, tint: palette.dangerColor) }
                if let info = social.statusMessage { PeopleBanner(text: info, tint: palette.infoColor) }
            }
            .padding(.bottom, 10)
        }
        .onDisappear { password = "" }
    }

    private func submit() {
        let e = email, p = password
        Task {
            if signUp { await social.signUpWithEmail(email: e, password: p) } else { await social.signInWithEmail(email: e, password: p) }
        }
    }
}

// MARK: - Persistent call bar (shown above every page while a call/voice room is live)

struct CallStatusBar: View {
    let people: PeopleCoordinator
    let palette: ThemePalette
    let isID: Bool
    var onOpen: () -> Void

    private var calls: CallManager { people.calls }

    var body: some View {
        let call = calls.call
        let room = calls.room
        if call.phase != .idle || call.error != nil {
            bar(
                title: people.displayName(call.peer ?? ""),
                subtitle: callSubtitle(call),
                speaking: call.peer.map { calls.isSpeaking($0) } ?? false,
                muted: call.muted, deafened: call.deafened,
                incoming: call.phase == .incoming,
                error: call.error,
                onMute: { calls.toggleMute() }, onDeafen: { calls.toggleDeafen() },
                onAccept: { Task { await calls.acceptCall() } }, onDecline: { calls.declineCall() },
                onLeave: { calls.hangUp() }
            )
        } else if room.groupId != nil {
            let name = people.groups.first { $0.id == room.groupId }?.name ?? (isID ? "Grup" : "Group")
            bar(
                title: "🔊 \(name)",
                subtitle: room.error ?? (room.joining ? (isID ? "Bergabung…" : "Joining…") : "\(room.members.count)/6 · \(room.members.map { people.displayName($0) }.joined(separator: ", "))"),
                speaking: room.members.contains { calls.isSpeaking($0) },
                muted: room.muted, deafened: room.deafened, incoming: false, error: room.error,
                onMute: { calls.toggleRoomMute() }, onDeafen: { calls.toggleRoomDeafen() },
                onAccept: {}, onDecline: {}, onLeave: { calls.leaveRoom() }
            )
        }
    }

    private func callSubtitle(_ c: DirectCallState) -> String {
        if let e = c.error { return e }
        switch c.phase {
        case .calling: return isID ? "Memanggil…" : "Calling…"
        case .incoming: return isID ? "Panggilan suara masuk" : "Incoming voice call"
        case .connecting: return isID ? "Menyambung…" : "Connecting…"
        case .active: return PeopleText.since(c.since)
        case .idle: return ""
        }
    }

    @ViewBuilder
    private func bar(title: String, subtitle: String, speaking: Bool, muted: Bool, deafened: Bool, incoming: Bool, error: String?,
                     onMute: @escaping () -> Void, onDeafen: @escaping () -> Void, onAccept: @escaping () -> Void,
                     onDecline: @escaping () -> Void, onLeave: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Circle().fill(error != nil ? ThemePalette.danger : (speaking ? ThemePalette.charge : palette.text3)).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                Text(subtitle).font(.system(size: 9.5)).foregroundStyle(error != nil ? palette.dangerColor : palette.text2).lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            Spacer(minLength: 4)
            if error == nil {
                if incoming {
                    PeopleIconButton(palette: palette, icon: "phone.fill", help: isID ? "Terima" : "Accept", tint: ThemePalette.charge, action: onAccept)
                    PeopleIconButton(palette: palette, icon: "phone.down.fill", help: isID ? "Tolak" : "Decline", tint: ThemePalette.danger, action: onDecline)
                } else {
                    PeopleIconButton(palette: palette, icon: muted ? "mic.slash.fill" : "mic.fill", help: muted ? (isID ? "Bunyikan" : "Unmute") : (isID ? "Bisukan" : "Mute"), tint: muted ? ThemePalette.danger : nil, action: onMute)
                    PeopleIconButton(palette: palette, icon: deafened ? "speaker.slash.fill" : "speaker.wave.2.fill", help: deafened ? (isID ? "Dengar lagi" : "Undeafen") : (isID ? "Tulikan" : "Deafen"), tint: deafened ? ThemePalette.danger : nil, action: onDeafen)
                    PeopleIconButton(palette: palette, icon: "phone.down.fill", help: isID ? "Keluar" : "Leave", tint: ThemePalette.danger, action: onLeave)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.rim, lineWidth: 1))
    }
}
