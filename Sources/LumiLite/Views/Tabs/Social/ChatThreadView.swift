import AppKit
import LumiLiteCore
import SwiftUI
import UniformTypeIdentifiers

/// DM or group chat (Lumi chat views): E2EE status, bubbles with replies/mentions/photos, read receipts,
/// quick emotes, Enter to send, call / voice buttons.
struct ChatThreadView: View {
    let people: PeopleCoordinator
    let ref: ConversationRef
    let palette: ThemePalette
    let isID: Bool
    let settings: LumiSettings

    @State private var draft = ""
    @State private var replyTo: ChatItem?
    @State private var sendError: String?
    @State private var sending = false
    @State private var safety: [String]?
    @State private var showSafety = false

    static let emotes = ["👍", "😂", "❤️", "🔥", "🎉", "😮", "😢", "🙏", "📚", "☕️"]

    private var me: String? { people.myId }

    private var items: [ChatItem] {
        switch ref {
        case .direct(let p): return people.dmThreads[p] ?? []
        case .group(let g): return people.groupThreads[g] ?? []
        }
    }

    private var group: PeopleGroup? {
        if case .group(let g) = ref { return people.groups.first { $0.id == g } }
        return nil
    }

    private var peerId: String? {
        if case .direct(let p) = ref { return p }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            encryptionLine
            messages
            if let sendError { PeopleBanner(text: sendError, tint: palette.dangerColor) { self.sendError = nil } }
            composer
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            PeopleIconButton(palette: palette, icon: "chevron.left", help: isID ? "Kembali" : "Back") {
                Task { await people.open(nil) }
            }
            if let peerId {
                let profile = people.profile(for: peerId)
                PeopleAvatar(profile: profile, size: 22, presence: profile?.effectivePresence(), speaking: people.calls.isSpeaking(peerId))
                Text(profile?.effectiveDisplayName ?? "…").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
            } else if let group {
                Circle().fill(Color(hex: group.color)).frame(width: 18, height: 18)
                    .overlay(Text(group.emoji.isEmpty ? String(group.name.prefix(1)) : group.emoji).font(.system(size: 9, weight: .bold)).foregroundStyle(.white))
                Text(group.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                Text("· \(group.members.count)").font(.system(size: 10)).foregroundStyle(palette.text3)
            }
            Spacer(minLength: 4)
            if let peerId {
                PeopleIconButton(palette: palette, icon: "checkmark.shield", help: isID ? "Verifikasi kode keamanan" : "Verify safety number") {
                    Task { safety = await people.safetyNumber(peerId: peerId); showSafety = true }
                }
                .popover(isPresented: $showSafety) { safetyPopover }
                PeopleIconButton(palette: palette, icon: "phone.fill", help: isID ? "Panggilan suara" : "Voice call", tint: ThemePalette.charge) {
                    Task { await people.calls.startCall(to: peerId) }
                }
                .disabled(people.calls.isBusy)
            } else if let group {
                let inRoom = people.calls.room.groupId == group.id
                PeopleIconButton(palette: palette, icon: inRoom ? "phone.down.fill" : "waveform", help: inRoom ? (isID ? "Keluar voice" : "Leave voice") : (isID ? "Gabung voice (maks 6)" : "Join voice (max 6)"),
                                 tint: inRoom ? ThemePalette.danger : ThemePalette.charge) {
                    if inRoom { people.calls.leaveRoom() } else { Task { await people.calls.joinRoom(group.id) } }
                }
                .disabled(!inRoom && people.calls.isBusy)
            }
        }
    }

    private var safetyPopover: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(isID ? "Kode keamanan" : "Safety number").font(.system(size: 12, weight: .bold))
            if let safety {
                Text(stride(from: 0, to: safety.count, by: 4).map { safety[$0..<min($0 + 4, safety.count)].joined(separator: " ") }.joined(separator: "\n"))
                    .font(.system(size: 12, design: .monospaced))
                Text(isID ? "Bandingkan dengan yang terlihat di perangkat temanmu." : "Compare it with what your friend sees on their device.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            } else {
                Text(isID ? "Temanmu belum menyalakan chat terenkripsi." : "Your friend hasn't turned on encrypted chat yet.")
                    .font(.system(size: 10.5))
            }
        }
        .padding(12)
        .frame(width: 240)
    }

    private var encryptionLine: some View {
        let (icon, text, color): (String, String, Color) = {
            if case .group(let g) = ref, let notice = people.groupKeyNotice[g] { return ("key", notice, palette.warnColor) }
            switch people.e2ee {
            case .ready:
                if let peerId, people.dmEncryptionMode(peerId: peerId) == "peer-missing" {
                    return ("lock.open", isID ? "Temanmu belum menyalakan enkripsi, pesan dikirim biasa." : "They haven't set up encryption yet, messages go unencrypted.", palette.warnColor)
                }
                if case .group(let g) = ref, !people.membersWithoutKeys(gid: g).isEmpty {
                    let names = people.membersWithoutKeys(gid: g).map { people.displayName($0) }.joined(separator: ", ")
                    return ("lock.fill", (isID ? "Terenkripsi end-to-end. Belum punya kunci: " : "End-to-end encrypted. No key yet: ") + names, palette.text3)
                }
                return ("lock.fill", isID ? "Terenkripsi end-to-end" : "End-to-end encrypted", palette.text3)
            case .loading: return ("hourglass", isID ? "Menyiapkan enkripsi…" : "Starting encryption…", palette.text3)
            case .unavailable, .off: return ("lock.open", isID ? "Server belum mendukung enkripsi; pesan tidak terenkripsi." : "This server has no encryption yet; messages aren't encrypted.", palette.warnColor)
            default: return ("lock.trianglebadge.exclamationmark", isID ? "Buka kunci chat terenkripsi di Profil." : "Unlock encrypted chat in Profile.", palette.warnColor)
            }
        }()
        return HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 9))
            Text(text).font(.system(size: 9.5)).lineLimit(2)
        }
        .foregroundStyle(color)
    }

    // MARK: Messages

    private var bubbleTransition: AnyTransition {
        switch settings.chatAnim {
        case .slide: return .move(edge: .bottom).combined(with: .opacity)
        case .pop: return .scale(scale: 0.6).combined(with: .opacity)
        case .rise: return .offset(y: 14).combined(with: .opacity)
        }
    }

    private var lastMineId: String? { items.last(where: { $0.senderId == me && !$0.isSystem })?.id }

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if items.isEmpty && !people.isLoadingThread {
                        Text(isID ? "Belum ada pesan. Sapa duluan 👋" : "No messages yet. Say hi 👋")
                            .font(.system(size: 10.5)).foregroundStyle(palette.text3).padding(.top, 8)
                    }
                    ForEach(items) { item in
                        bubble(item).id(item.id).transition(bubbleTransition)
                    }
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.82), value: items.count)
            }
            .onChange(of: items.count) { _, _ in
                if let last = items.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
            .onAppear { if let last = items.last { proxy.scrollTo(last.id, anchor: .bottom) } }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func bubble(_ item: ChatItem) -> some View {
        let mine = item.senderId == me
        if item.isSystem {
            Text(item.kind == "join" ? "\(people.displayName(item.senderId)) \(isID ? "bergabung" : "joined")" : "🔊 \(people.displayName(item.senderId))")
                .font(.system(size: 9.5)).foregroundStyle(palette.text3).frame(maxWidth: .infinity)
        } else {
            HStack(alignment: .bottom, spacing: 5) {
                if mine { Spacer(minLength: 40) }
                if !mine, group != nil { PeopleAvatar(profile: people.profile(for: item.senderId), size: 18) }
                VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                    if !mine, group != nil {
                        Text(people.displayName(item.senderId)).font(.system(size: 9, weight: .semibold)).foregroundStyle(palette.text3)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if let q = people.quote(for: item) {
                            HStack(spacing: 4) {
                                Rectangle().fill(palette.accent).frame(width: 2)
                                Text("\(people.displayName(q.senderId)): \(q.lock == .locked ? "🔒" : (q.media != nil ? "📷 " : "") + q.text)")
                                    .font(.system(size: 9.5)).lineLimit(2)
                            }
                            .opacity(0.75)
                        }
                        if let media = item.media { ChatMediaView(people: people, media: media, palette: palette) }
                        if item.lock == .locked {
                            Label(isID ? "Tidak bisa dibuka di Mac ini" : "Can't be decrypted on this Mac", systemImage: "lock.trianglebadge.exclamationmark")
                                .font(.system(size: 10.5).italic())
                        } else if !item.text.isEmpty {
                            Text(mentionText(item.text)).font(.system(size: 11.5)).textSelection(.enabled)
                        }
                    }
                    .foregroundStyle(mine ? palette.onAccent : palette.foreground)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(mine ? palette.accent : palette.raised))
                    .contextMenu {
                        Button(isID ? "Balas" : "Reply") { replyTo = item }
                        if !item.text.isEmpty {
                            Button(isID ? "Salin" : "Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(item.text, forType: .string)
                            }
                        }
                    }
                    HStack(spacing: 3) {
                        if item.lock == .encrypted { Image(systemName: "lock.fill").font(.system(size: 7)) }
                        Text(PeopleText.time(item.createdAt))
                        if mine, item.id == lastMineId, peerId != nil {
                            Text(item.readAt != nil ? (isID ? "· Dilihat" : "· Seen") : (isID ? "· Terkirim" : "· Sent"))
                        }
                    }
                    .font(.system(size: 8.5)).foregroundStyle(palette.text3)
                }
                if !mine { Spacer(minLength: 40) }
            }
        }
    }

    /// Highlights `@username` mentions.
    private func mentionText(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        guard let regex = try? NSRegularExpression(pattern: "@[A-Za-z0-9_]{3,20}") else { return out }
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text), let ar = Range(r, in: out) else { continue }
            out[ar].font = .system(size: 11.5, weight: .bold)
            out[ar].underlineStyle = .single
        }
        return out
    }

    // MARK: Composer

    private var mentionQuery: String? {
        guard group != nil, let at = draft.lastIndex(of: "@") else { return nil }
        let tail = draft[draft.index(after: at)...]
        guard !tail.contains(" "), tail.count <= 20 else { return nil }
        return String(tail).lowercased()
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let replyTo {
                HStack {
                    Text((isID ? "Membalas " : "Replying to ") + people.displayName(replyTo.senderId) + ": " + (replyTo.media != nil ? "📷" : replyTo.text))
                        .font(.system(size: 9.5)).foregroundStyle(palette.text2).lineLimit(1)
                    Spacer()
                    Button { self.replyTo = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.plain).foregroundStyle(palette.text3)
                }
            }
            if let q = mentionQuery, let group {
                let matches = group.members.filter { $0.id != me && (q.isEmpty || $0.username.lowercased().hasPrefix(q)) }.prefix(5)
                if !matches.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(Array(matches)) { p in
                            Button("@\(p.username)") {
                                if let at = draft.lastIndex(of: "@") { draft = String(draft[..<at]) + "@\(p.username) " }
                            }
                            .buttonStyle(.plain).font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(palette.raised))
                        }
                    }
                }
            }
            HStack(spacing: 3) {
                ForEach(Self.emotes, id: \.self) { e in
                    Button(e) { send(text: e) }.buttonStyle(.plain).font(.system(size: 13))
                }
            }
            HStack(spacing: 5) {
                PeopleIconButton(palette: palette, icon: "photo", help: isID ? "Kirim foto (maks 6)" : "Send photos (up to 6)", action: pickPhotos)
                TextField(isID ? "Tulis pesan…" : "Message…", text: $draft)
                    .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(palette.foreground)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))
                    .onSubmit { send(text: draft) }
                if sending { ProgressView().controlSize(.mini) } else {
                    PeopleIconButton(palette: palette, icon: "arrow.up", help: isID ? "Kirim" : "Send", tint: palette.legibleAccent) { send(text: draft) }
                }
            }
        }
    }

    private func send(text: String) {
        let body = text
        let reply = replyTo?.id
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        draft = ""
        replyTo = nil
        sending = true
        Task {
            sendError = await people.send(body, to: ref, replyTo: reply)
            if sendError != nil { draft = body }
            sending = false
        }
    }

    private func pickPhotos() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.message = isID ? "Pilih hingga 6 foto" : "Choose up to 6 photos"
        guard panel.runModal() == .OK else { return }
        let urls = Array(panel.urls.prefix(6))
        let caption = draft
        draft = ""
        sending = true
        Task {
            for (i, url) in urls.enumerated() {
                if let err = await people.sendPhoto(fileURL: url, caption: i == 0 ? caption : "", to: ref) { sendError = err; break }
            }
            sending = false
        }
    }
}

/// Photo bubble: thumbnail first, then the decrypted image from `chat-media` (or a GIPHY URL for GIFs).
struct ChatMediaView: View {
    let people: PeopleCoordinator
    let media: ChatMedia
    let palette: ThemePalette
    @State private var image: NSImage?
    @State private var failed = false

    private var size: CGSize {
        let maxW: CGFloat = 180
        let ratio = CGFloat(media.height) / CGFloat(max(1, media.width))
        return CGSize(width: maxW, height: min(220, maxW * ratio))
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else if let url = media.url ?? media.preview {
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { placeholder }
            } else if failed {
                Label("Photo expired", systemImage: "photo.badge.exclamationmark").font(.system(size: 10)).foregroundStyle(palette.text3)
            } else {
                placeholder
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: media.path) {
            guard media.path != nil, image == nil else { return }
            if let data = await people.loadMedia(media), let img = NSImage(data: data) { image = img } else { failed = true }
        }
    }

    @ViewBuilder private var placeholder: some View {
        if let thumb = media.thumb, let comma = thumb.firstIndex(of: ","),
           let data = Data(base64Encoded: String(thumb[thumb.index(after: comma)...])), let img = NSImage(data: data) {
            Image(nsImage: img).resizable().scaledToFill().blur(radius: 6)
        } else {
            Rectangle().fill(palette.pressed)
        }
    }
}
