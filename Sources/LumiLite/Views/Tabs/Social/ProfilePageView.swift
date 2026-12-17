import AppKit
import LumiLiteCore
import SwiftUI

/// People › Profile: identity (avatar, name, @username with live check), status + templates,
/// availability, sharing, stats, live connection, encrypted chat key, local data and sign out.
struct ProfilePageView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var displayName = ""
    @State private var username = ""
    @State private var status = ""
    @State private var checker: UsernameAvailabilityChecker?
    @State private var confirmUsername = false
    @State private var saving = false
    @State private var error: String?
    @State private var info: String?
    @State private var passphrase = ""
    @State private var keyBusy = false
    @State private var confirmFresh = false
    @State private var confirmDisconnect = false
    @State private var loadedFor: String?

    private var people: PeopleCoordinator { viewModel.peopleCoordinator }
    private var social: SocialCoordinator { viewModel.socialCoordinator }
    private var isID: Bool { viewModel.settings.language == .id }
    private var profile: SocialProfile? { social.currentProfile }

    var body: some View {
        PeoplePageView(page: .profile, viewModel: viewModel, palette: palette) {
            if social.needsProfileSetup {
                ProfileSetupView(people: people, palette: palette, isID: isID, isEditing: false)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 12) {
                        if let error { PeopleBanner(text: error, tint: palette.dangerColor) { self.error = nil } }
                        if let info { PeopleBanner(text: info, tint: palette.infoColor) { self.info = nil } }
                        identity
                        statusSection
                        availability
                        sharing
                        stats
                        connection
                        encryption
                        localData
                    }
                    .padding(.bottom, 12)
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: profile?.id) { _, _ in load() }
        .onDisappear {
            checker?.cancel()
            passphrase = ""
        }
        .confirmationDialog(isID ? "Ganti username?" : "Change your username?", isPresented: $confirmUsername) {
            Button(isID ? "Ya, ganti" : "Yes, change it") { saveIdentity(force: true) }
            Button((isID ? "Tetap @" : "Keep @") + (profile?.username ?? ""), role: .cancel) {}
        } message: {
            Text(isID ? "Username kamu menjadi @\(cleanUsername). Teman yang mencari username lama tidak akan menemukanmu lagi."
                      : "Your username becomes @\(cleanUsername). Friends searching your old one won't find you anymore.")
        }
        .confirmationDialog(isID ? "Mulai kunci baru?" : "Start a fresh key?", isPresented: $confirmFresh) {
            Button(isID ? "Mulai baru" : "Start fresh", role: .destructive) { runKey { await people.startFreshKey() } }
        } message: {
            Text(isID ? "Pesan terenkripsi lama tidak bisa dibaca lagi di Mac ini." : "Older encrypted messages can't be read on this Mac anymore.")
        }
        .confirmationDialog(isID ? "Putuskan semuanya?" : "Disconnect everything?", isPresented: $confirmDisconnect) {
            Button(isID ? "Putuskan & hapus kunci" : "Disconnect & delete keys", role: .destructive) { Task { await people.disconnectEverything() } }
        } message: {
            Text(isID ? "Keluar, lalu hapus kunci chat terenkripsi dari Keychain Mac ini. Tanpa cadangan, pesan lama tidak bisa dibuka lagi di sini."
                      : "Signs out and deletes this Mac's encrypted-chat key from the Keychain. Without a backup, old messages can't be opened here again.")
        }
    }

    private func load() {
        guard let p = profile, loadedFor != p.id else { return }
        loadedFor = p.id
        displayName = p.displayName
        username = p.username
        status = p.status ?? ""
        if checker == nil { checker = people.usernameChecker() }
    }

    private var cleanUsername: String { username.trimmingCharacters(in: .whitespaces).lowercased() }

    // MARK: Identity

    private var identity: some View {
        PeopleSection(palette: palette, title: isID ? "Profil" : "Profile") {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 4) {
                    PeopleAvatar(profile: profile, size: 52, presence: profile?.presence)
                    Button(isID ? "Unggah foto" : "Upload photo", action: pickAvatar)
                        .buttonStyle(.plain).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(palette.legibleAccent)
                    if profile?.avatarURL != nil {
                        Button(isID ? "Hapus foto" : "Remove photo") { update { await people.updateProfile(avatarDataURL: .some(nil)) } }
                            .buttonStyle(.plain).font(.system(size: 9.5)).foregroundStyle(palette.text3)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    PeopleField(palette: palette, placeholder: isID ? "Nama tampilan" : "Display name", text: $displayName) { saveIdentity(force: false) }
                    PeopleField(palette: palette, prefix: "@", placeholder: "username", text: $username) { saveIdentity(force: false) }
                        .onChange(of: username) { _, v in checker?.update(v, currentUsername: profile?.username) }
                    if let checker { UsernameAvailabilityLine(state: checker.state, palette: palette, isID: isID) }
                    PeopleButton(palette: palette, title: isID ? "Simpan" : "Save", kind: .primary, busy: saving, disabled: !identityDirty || !usernameOK) {
                        saveIdentity(force: false)
                    }
                }
            }
            HStack(spacing: 5) {
                ForEach(PeopleCoordinator.avatarEmojis, id: \.self) { e in
                    Button(e) { update { await people.updateProfile(avatarEmoji: e) } }
                        .buttonStyle(.plain).font(.system(size: 15))
                        .padding(2)
                        .background(Circle().fill(profile?.avatarEmoji == e ? palette.raised : Color.clear))
                }
            }
            HStack(spacing: 6) {
                ForEach(LumiSettings.accentSwatches, id: \.self) { hex in
                    Circle().fill(Color(hex: hex)).frame(width: 16, height: 16)
                        .overlay(Circle().stroke(palette.foreground, lineWidth: profile?.avatarColor?.lowercased() == hex ? 2 : 0))
                        .onTapGesture { update { await people.updateProfile(avatarColor: hex) } }
                }
            }
        }
    }

    private var identityDirty: Bool {
        guard let p = profile else { return false }
        return displayName.trimmingCharacters(in: .whitespaces) != p.displayName || cleanUsername != p.username.lowercased()
    }

    private var usernameOK: Bool {
        cleanUsername == profile?.username.lowercased() || (checker?.state.allowsSave ?? false)
    }

    private func saveIdentity(force: Bool) {
        guard let p = profile, identityDirty, usernameOK else { return }
        let changingName = cleanUsername != p.username.lowercased()
        if changingName && !force { confirmUsername = true; return }
        let u = changingName ? cleanUsername : nil
        let d = displayName.trimmingCharacters(in: .whitespaces) != p.displayName ? displayName : nil
        saving = true
        Task {
            error = await people.updateProfile(username: u, displayName: d)
            saving = false
            if error == nil { info = isID ? "Profil disimpan" : "Profile saved"; loadedFor = nil; load() }
        }
    }

    private func pickAvatar() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = ChatImageEncoder.avatarDataURL(fileURL: url) else { error = isID ? "Gambar tidak bisa dibaca" : "Couldn't read that image"; return }
        update { await people.updateProfile(avatarDataURL: .some(data)) }
    }

    private func update(_ op: @escaping () async -> String?) {
        Task { error = await op() }
    }

    // MARK: Status

    private var statusSection: some View {
        PeopleSection(palette: palette, title: "Status") {
            HStack(spacing: 6) {
                PeopleField(palette: palette, placeholder: isID ? "Apa yang sedang kamu lakukan?" : "What are you up to?", text: $status) { saveStatus(status) }
                    .onChange(of: status) { _, v in if v.count > 80 { status = String(v.prefix(80)) } }
                PeopleButton(palette: palette, title: isID ? "Atur" : "Set", disabled: status == (profile?.status ?? "")) { saveStatus(status) }
                if !(profile?.status ?? "").isEmpty {
                    PeopleButton(palette: palette, title: isID ? "Hapus" : "Clear") { status = ""; saveStatus("") }
                }
            }
            FlowChips(items: PeopleCoordinator.statusTemplates.map { ($0, $0) }, selected: [profile?.status ?? ""], palette: palette) { t in
                status = t
                saveStatus(t)
            }
        }
    }

    private func saveStatus(_ s: String) {
        update { await people.updateProfile(status: s) }
    }

    // MARK: Availability (Lumi presence)

    private var availability: some View {
        PeopleSection(palette: palette, title: isID ? "Ketersediaan" : "Availability") {
            ForEach([SocialPresenceState.online, .idle, .dnd, .invisible], id: \.self) { s in
                let selected = (profile?.presence ?? .online) == s
                Button {
                    update { await people.updateProfile(presence: s) }
                } label: {
                    HStack(spacing: 7) {
                        PresenceDot(state: s, size: 9)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(PeopleText.availability(s, isID: isID)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground)
                            Text(availabilityHint(s)).font(.system(size: 9.5)).foregroundStyle(palette.text3)
                        }
                        Spacer()
                        if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(palette.legibleAccent) }
                    }
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? palette.raised : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if people.autoAway {
                Text(isID ? "Otomatis Pergi karena tidak aktif 5 menit." : "Set to Away after 5 minutes idle.").font(.system(size: 9.5)).foregroundStyle(palette.text3)
            }
        }
    }

    private func availabilityHint(_ s: SocialPresenceState) -> String {
        switch s {
        case .online: return isID ? "Teman melihat kamu ada" : "Friends see you are around"
        case .idle: return isID ? "Menyala sendiri setelah 5 menit" : "Switches on by itself after 5 minutes"
        case .dnd: return isID ? "Notifikasi pesan dibisukan" : "Message alerts are muted"
        case .invisible: return isID ? "Teman melihatmu offline" : "Friends see you as offline"
        case .offline: return ""
        }
    }

    // MARK: Sharing

    private var sharing: some View {
        PeopleSection(palette: palette, title: isID ? "Berbagi" : "Sharing") {
            Toggle(isOn: Binding(get: { social.shareStudyEnabled }, set: { v in Task { await social.setShareStudy(v) } })) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(isID ? "Bagikan waktu belajarku" : "Share my study time").font(.system(size: 11.5)).foregroundStyle(palette.foreground)
                    Text(isID ? "Muncul di peringkat dan status belajar" : "Shows up in ranks and live study status").font(.system(size: 9.5)).foregroundStyle(palette.text3)
                }
            }
            .toggleStyle(.switch).controlSize(.mini)
            Toggle(isOn: Binding(get: { viewModel.settings.shareActivity }, set: { v in
                viewModel.settings.shareActivity = v
                if !v { Task { await people.publishActivity(nil) } }
            })) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(isID ? "Bagikan apa yang sedang kulakukan" : "Share what I'm doing").font(.system(size: 11.5)).foregroundStyle(palette.foreground)
                    Text(isID ? "Teman melihat lagu yang diputar" : "Friends see what's playing").font(.system(size: 9.5)).foregroundStyle(palette.text3)
                }
            }
            .toggleStyle(.switch).controlSize(.mini)
            Toggle(isOn: Binding(get: { viewModel.settings.readReceipts }, set: { v in viewModel.setReadReceipts(v) })) {
                Text(isID ? "Kirim tanda dibaca" : "Send read receipts").font(.system(size: 11.5)).foregroundStyle(palette.foreground)
            }
            .toggleStyle(.switch).controlSize(.mini)
        }
    }

    // MARK: Stats

    private var stats: some View {
        let s = social.studyTracker.computeStats()
        return PeopleSection(palette: palette, title: isID ? "Statistik" : "Stats") {
            HStack(spacing: 6) {
                statTile(PeopleText.minutes(s.todayMinutes), isID ? "Hari ini" : "Today")
                statTile(PeopleText.minutes(s.weekMinutes), isID ? "7 hari" : "7 days")
                statTile("🔥 \(s.currentStreakDays)", isID ? "Runtunan" : "Streak")
                statTile("\(s.longestStreakDays)", isID ? "Terpanjang" : "Best")
            }
            HStack(spacing: 6) {
                statTile("\(people.friendProfiles.count)", isID ? "Teman" : "Friends")
                statTile("\(people.groups.count)", isID ? "Grup" : "Groups")
                statTile(PeopleText.minutes(s.monthMinutes), isID ? "30 hari" : "30 days")
            }
        }
    }

    private func statTile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.system(size: 12.5, weight: .bold, design: .rounded)).foregroundStyle(palette.foreground).lineLimit(1)
            Text(label).font(.system(size: 9)).foregroundStyle(palette.text3)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
    }

    // MARK: Live connection & account

    private var connection: some View {
        PeopleSection(palette: palette, title: isID ? "Koneksi" : "Connection") {
            HStack(spacing: 6) {
                ConnectionPill(social: social, palette: palette, isID: isID)
                Text(people.isPollerRunning ? (isID ? "Cadangan refresh tiap 60 dtk" : "Backup refresh every 60 s") : "")
                    .font(.system(size: 9.5)).foregroundStyle(palette.text3)
                Spacer()
                PeopleButton(palette: palette, title: isID ? "Sambung ulang" : "Reconnect") { social.connectRealtimeIfSignedIn() }
            }
            if case .signedIn(_, let email) = social.accountMode, let email {
                Text((isID ? "Masuk sebagai " : "Signed in as ") + email).font(.system(size: 10)).foregroundStyle(palette.text2)
            }
        }
    }

    // MARK: Encrypted chat key

    private var encryption: some View {
        PeopleSection(palette: palette, title: isID ? "Chat terenkripsi" : "Encrypted chat") {
            let (title, detail, tint) = e2eeCopy
            HStack(spacing: 5) {
                Image(systemName: people.e2ee == .ready ? "lock.fill" : "lock.trianglebadge.exclamationmark").font(.system(size: 10))
                Text(title).font(.system(size: 11.5, weight: .semibold))
                if let kid = people.myKid { Text(String(kid.prefix(8))).font(.system(size: 9, design: .monospaced)).foregroundStyle(palette.text3) }
            }
            .foregroundStyle(tint)
            Text(detail).font(.system(size: 10)).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            switch people.e2ee {
            case .ready:
                passphraseRow(button: people.backedUp ? (isID ? "Perbarui cadangan" : "Update backup") : (isID ? "Cadangkan kunci" : "Back up key")) {
                    let p = passphrase
                    return await people.backUpKey(passphrase: p)
                }
                PeopleButton(palette: palette, title: isID ? "Mulai kunci baru" : "Start a fresh key", kind: .danger) { confirmFresh = true }
            case .needsRestore:
                passphraseRow(button: isID ? "Pulihkan" : "Restore") {
                    let p = passphrase
                    return await people.restoreKey(passphrase: p)
                }
                PeopleButton(palette: palette, title: isID ? "Mulai kunci baru" : "Start a fresh key", kind: .danger) { confirmFresh = true }
            case .replaced:
                HStack {
                    PeopleButton(palette: palette, title: isID ? "Pakai kunci Mac ini" : "Use this Mac's key", kind: .primary, busy: keyBusy) { runKey { await people.useThisMacKey() } }
                    if people.hasBackup {
                        PeopleButton(palette: palette, title: isID ? "Pulihkan dari cadangan" : "Restore from backup") { runKey { await people.restoreKey(passphrase: passphrase) } }
                    }
                }
                if people.hasBackup { SecureField(isID ? "Frasa sandi cadangan" : "Backup passphrase", text: $passphrase).textFieldStyle(.roundedBorder).font(.system(size: 11)) }
            case .lost:
                PeopleButton(palette: palette, title: isID ? "Mulai kunci baru" : "Start a fresh key", kind: .primary) { confirmFresh = true }
            case .error:
                PeopleButton(palette: palette, title: isID ? "Coba lagi" : "Try again") { Task { await people.bootstrapE2EE() } }
            default:
                EmptyView()
            }
        }
    }

    private var e2eeCopy: (String, String, Color) {
        switch people.e2ee {
        case .ready:
            return (isID ? "Aktif" : "On",
                    people.backedUp ? (isID ? "Kunci privat ada di Keychain Mac ini dan sudah dicadangkan dengan frasa sandi." : "Your private key lives in this Mac's Keychain and is backed up with a passphrase.")
                                    : (isID ? "Kunci privat ada di Keychain Mac ini. Cadangkan agar bisa membuka pesan di perangkat lain." : "Your private key lives in this Mac's Keychain. Back it up to read messages on another device."),
                    palette.chargeColor)
        case .loading: return (isID ? "Menyiapkan…" : "Starting…", "", palette.text2)
        case .needsRestore: return (isID ? "Perlu dipulihkan" : "Needs restoring", isID ? "Akun ini punya kunci di perangkat lain. Masukkan frasa sandi cadangan untuk membuka pesan di sini." : "This account has a key on another device. Enter the backup passphrase to read messages here.", palette.warnColor)
        case .replaced: return (isID ? "Kunci diganti" : "Key replaced", isID ? "Perangkat lain memasang kunci baru. Pakai kunci Mac ini lagi atau pulihkan cadangan." : "Another device set a newer key. Use this Mac's key again or restore the backup.", palette.warnColor)
        case .lost: return (isID ? "Kunci tidak ada di sini" : "Key not on this Mac", isID ? "Tidak ada cadangan. Mulai kunci baru; pesan lama tetap terkunci." : "There's no backup. Start a fresh key; older messages stay locked.", palette.warnColor)
        case .unavailable: return (isID ? "Tidak tersedia" : "Unavailable", isID ? "Server belum menjalankan e2ee.sql, jadi pesan dikirim tanpa enkripsi." : "The server hasn't run e2ee.sql, so messages are sent unencrypted.", palette.warnColor)
        case .off: return (isID ? "Mati" : "Off", "", palette.text2)
        case .error(let m): return (isID ? "Galat" : "Error", m, palette.dangerColor)
        }
    }

    @ViewBuilder
    private func passphraseRow(button: String, action: @escaping () async -> String?) -> some View {
        HStack(spacing: 6) {
            SecureField(isID ? "Frasa sandi (8+ karakter)" : "Passphrase (8+ characters)", text: $passphrase)
                .textFieldStyle(.plain).font(.system(size: 11.5)).foregroundStyle(palette.foreground)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
            PeopleButton(palette: palette, title: button, kind: .primary, busy: keyBusy, disabled: passphrase.count < 8) { runKey(action) }
        }
    }

    private func runKey(_ op: @escaping () async -> String?) {
        keyBusy = true
        Task {
            let r = await op()
            keyBusy = false
            passphrase = ""
            if let r { error = r } else { info = isID ? "Beres" : "Done" }
        }
    }

    // MARK: Local data & sign out

    private var localData: some View {
        PeopleSection(palette: palette, title: isID ? "Yang disimpan di komputer ini" : "What's kept on this computer") {
            Text(isID ? "Token login dan kunci chat terenkripsi disimpan di Keychain. Riwayat belajar lokal tetap ada saat keluar."
                      : "Sign-in tokens and the encrypted-chat key are kept in the Keychain. Local study history stays when you sign out.")
                .font(.system(size: 10)).foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            Text(isID ? "Data Campus tetap di Mac ini dan tidak dihapus oleh Putuskan semuanya: cache kursi ujian SIBANGKU, nama & pilihan mata kuliah, serta Inbox/Nilai/Forum. Nama & pilihan direset lewat Campus › Kelas › Mulai ulang; cache lain diperbarui saat sinkron berikutnya."
                      : "Campus data stays on this Mac and isn't removed by Disconnect everything: the SIBANGKU exam-seat cache, course names & picks, and Inbox/Grades/Forum. Reset names & picks from Campus › Classes › Start over; the other caches refresh on the next sync.")
                .font(.system(size: 10)).foregroundStyle(palette.text3).fixedSize(horizontal: false, vertical: true)
            HStack {
                PeopleButton(palette: palette, title: isID ? "Keluar" : "Sign out", icon: "rectangle.portrait.and.arrow.right", kind: .danger) {
                    Task { await people.signOut() }
                }
                PeopleButton(palette: palette, title: isID ? "Putuskan semuanya" : "Disconnect everything", kind: .danger) { confirmDisconnect = true }
            }
        }
    }
}
