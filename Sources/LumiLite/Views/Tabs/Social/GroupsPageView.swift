import AppKit
import LumiLiteCore
import SwiftUI

/// People › Groups: list + invites, 2-step create, join by code/link, group detail with live study
/// status, invite code (copy / new code), goal, voice room, chat, rename/colour/leave/delete.
struct GroupsPageView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    enum Mode: Equatable { case list, create, join, detail(String) }

    @State private var mode: Mode = .list
    @State private var createStep = 0
    @State private var newName = ""
    @State private var newColor = LumiSettings.accentSwatches[0]
    @State private var inviteDraft = ""
    @State private var invitees: [String] = []
    @State private var joinCode = ""
    @State private var busy = false
    @State private var localError: String?

    private var people: PeopleCoordinator { viewModel.peopleCoordinator }
    private var social: SocialCoordinator { viewModel.socialCoordinator }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        PeoplePageView(page: .groups, viewModel: viewModel, palette: palette) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if let localError { PeopleBanner(text: localError, tint: palette.dangerColor) { self.localError = nil } }
                    switch mode {
                    case .list: list
                    case .create: create
                    case .join: join
                    case .detail(let gid):
                        if let g = people.groups.first(where: { $0.id == gid }) {
                            GroupDetailView(people: people, group: g, palette: palette, isID: isID) { mode = .list }
                        } else {
                            list.onAppear { mode = .list }
                        }
                    }
                }
                .padding(.bottom, 10)
            }
        }
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        HStack(spacing: 6) {
            PeopleButton(palette: palette, title: isID ? "Buat grup" : "New group", icon: "plus", kind: .primary) {
                createStep = 0; newName = ""; invitees = []; inviteDraft = ""; mode = .create
            }
            PeopleButton(palette: palette, title: isID ? "Gabung pakai kode" : "Join with code", icon: "ticket") {
                joinCode = ""; mode = .join
            }
            Spacer()
        }
        if !people.groupInvites.isEmpty {
            PeopleSection(palette: palette, title: isID ? "Undangan" : "Invites") {
                ForEach(people.groupInvites) { inv in
                    HStack(spacing: 7) {
                        GroupBadge(name: inv.name, emoji: inv.emoji, color: inv.color, size: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(inv.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground)
                            if let from = inv.from {
                                Text((isID ? "dari " : "from ") + from.effectiveDisplayName).font(.system(size: 10)).foregroundStyle(palette.text3)
                            }
                        }
                        Spacer()
                        PeopleButton(palette: palette, title: isID ? "Gabung" : "Join", kind: .primary) { Task { await people.respondInvite(inv.groupId, accept: true) } }
                        PeopleButton(palette: palette, title: isID ? "Tolak" : "Decline") { Task { await people.respondInvite(inv.groupId, accept: false) } }
                    }
                }
            }
        }
        PeopleSection(palette: palette, title: (isID ? "Grup" : "Groups") + " · \(people.groups.count)") {
            if people.groups.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isID ? "Belum ada grup" : "No groups yet").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground)
                    Text(isID ? "Buat grup untuk belajar bareng, atau gabung pakai kode undangan dari teman."
                              : "Make one to study together, or join with an invite code from a friend.")
                        .font(.system(size: 10.5)).foregroundStyle(palette.text2)
                }
            }
            ForEach(people.groups) { g in
                groupRow(g)
            }
        }
    }

    private func groupRow(_ g: PeopleGroup) -> some View {
        let studying = g.members.filter { social.studyPresences[$0.id]?.state.lowercased() == "studying" }
        let unread = people.unreadGroup[g.id] ?? 0
        let inVoice = people.calls.room.groupId == g.id
        return HStack(spacing: 7) {
            GroupBadge(name: g.name, emoji: g.emoji, color: g.color, size: 28, avatarURL: g.avatarURL)
            VStack(alignment: .leading, spacing: 1) {
                Text(g.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                HStack(spacing: 4) {
                    Text("\(g.members.count) " + (isID ? "anggota" : (g.members.count == 1 ? "member" : "members")))
                    if !studying.isEmpty {
                        Text("· \(studying.count) " + (isID ? "belajar" : "studying")).foregroundStyle(palette.chargeColor)
                    }
                    if inVoice { Text("· 🔊") }
                }
                .font(.system(size: 10)).foregroundStyle(palette.text3)
            }
            Spacer()
            if unread > 0 {
                Text("\(min(unread, 99))").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1.5).background(Capsule().fill(ThemePalette.danger))
            }
            PeopleIconButton(palette: palette, icon: "bubble.left.and.bubble.right.fill", help: isID ? "Chat grup" : "Group chat") {
                Task { await people.open(.group(g.id)) }
            }
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(palette.text3)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { mode = .detail(g.id) }
    }

    // MARK: Create (Lumi: "Name your group" → "Who should be in it?")

    @ViewBuilder
    private var create: some View {
        HStack {
            PeopleIconButton(palette: palette, icon: "chevron.left", help: isID ? "Kembali" : "Back") {
                if createStep == 1 { createStep = 0 } else { mode = .list }
            }
            Text(createStep == 0 ? (isID ? "Beri nama grupmu" : "Name your group") : (isID ? "Siapa saja anggotanya?" : "Who should be in it?"))
                .font(.system(size: 12.5, weight: .bold)).foregroundStyle(palette.foreground)
            Spacer()
            Text("\(createStep + 1)/2").font(.system(size: 10)).foregroundStyle(palette.text3)
        }
        if createStep == 0 {
            PeopleField(palette: palette, placeholder: isID ? "Nama grup" : "Group name", text: $newName) { if !trimmedName.isEmpty { createStep = 1 } }
                .onChange(of: newName) { _, v in if v.count > 40 { newName = String(v.prefix(40)) } }
            HStack(spacing: 6) {
                ForEach(LumiSettings.accentSwatches, id: \.self) { hex in
                    Circle().fill(Color(hex: hex)).frame(width: 18, height: 18)
                        .overlay(Circle().stroke(palette.foreground, lineWidth: newColor == hex ? 2 : 0))
                        .onTapGesture { newColor = hex }
                }
            }
            PeopleButton(palette: palette, title: isID ? "Lanjut" : "Next", kind: .primary, disabled: trimmedName.isEmpty) { createStep = 1 }
        } else {
            Text(isID ? "Undang teman sekarang, atau lewati dan bagikan kode undangan nanti." : "Invite friends now, or skip and share the invite code later.")
                .font(.system(size: 10.5)).foregroundStyle(palette.text2)
            let friends = people.friendProfiles
            if !friends.isEmpty {
                FlowChips(items: friends.map { ($0.username, $0.effectiveDisplayName) }, selected: Set(invitees), palette: palette) { u in
                    if let i = invitees.firstIndex(of: u) { invitees.remove(at: i) } else { invitees.append(u) }
                }
            }
            HStack(spacing: 6) {
                PeopleField(palette: palette, prefix: "@", placeholder: isID ? "username lain" : "another username", text: $inviteDraft) { addDraft() }
                PeopleButton(palette: palette, title: isID ? "Tambah" : "Add", disabled: inviteDraft.isEmpty, action: addDraft)
            }
            if !invitees.isEmpty {
                Text(invitees.map { "@\($0)" }.joined(separator: ", ")).font(.system(size: 10)).foregroundStyle(palette.text2)
            }
            PeopleButton(palette: palette, title: invitees.isEmpty ? (isID ? "Buat grup" : "Create group") : (isID ? "Buat & undang" : "Create & invite"),
                         kind: .primary, busy: busy) {
                busy = true
                let name = trimmedName, color = newColor, users = invitees
                Task {
                    let result = await people.createGroup(name: name, color: color, invite: users)
                    busy = false
                    localError = result.error
                    if let id = result.id { mode = .detail(id) }
                }
            }
        }
    }

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func addDraft() {
        let u = inviteDraft.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "").lowercased()
        if !u.isEmpty, !invitees.contains(u) { invitees.append(u) }
        inviteDraft = ""
    }

    // MARK: Join

    @ViewBuilder
    private var join: some View {
        HStack {
            PeopleIconButton(palette: palette, icon: "chevron.left", help: isID ? "Kembali" : "Back") { mode = .list }
            Text(isID ? "Gabung pakai kode" : "Join with code").font(.system(size: 12.5, weight: .bold)).foregroundStyle(palette.foreground)
        }
        Text(isID ? "Tempel kode atau link undangan (dynamicisland://join/…)." : "Paste an invite code or link (dynamicisland://join/…).")
            .font(.system(size: 10.5)).foregroundStyle(palette.text2)
        PeopleField(palette: palette, placeholder: isID ? "Kode undangan" : "Invite code", text: $joinCode, onSubmit: submitJoin)
        HStack {
            PeopleButton(palette: palette, title: isID ? "Gabung" : "Join", kind: .primary, busy: busy, disabled: joinCode.trimmingCharacters(in: .whitespaces).isEmpty, action: submitJoin)
            PeopleButton(palette: palette, title: isID ? "Tempel" : "Paste", icon: "doc.on.clipboard") {
                joinCode = NSPasteboard.general.string(forType: .string) ?? ""
            }
        }
    }

    private func submitJoin() {
        let code = joinCode
        busy = true
        Task {
            localError = await people.joinGroup(input: code)
            busy = false
            if localError == nil { mode = .list }
        }
    }
}

// MARK: - Group detail

struct GroupDetailView: View {
    let people: PeopleCoordinator
    let group: PeopleGroup
    let palette: ThemePalette
    let isID: Bool
    var onBack: () -> Void

    @State private var inviteName = ""
    @State private var renaming = false
    @State private var renameText = ""
    @State private var goalMinutes = 60
    @State private var goalDays = 5
    @State private var editingGoal = false
    @State private var copied = false
    @State private var error: String?
    @State private var confirmLeave = false
    @State private var confirmDelete = false

    private var social: SocialCoordinator { people.social }
    private var isOwner: Bool { group.owner == people.myId }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let error { PeopleBanner(text: error, tint: palette.dangerColor) { self.error = nil } }
            voice
            members
            goal
            inviteCode
            danger
        }
        .confirmationDialog(isID ? "Keluar dari grup?" : "Leave this group?", isPresented: $confirmLeave) {
            Button(isID ? "Keluar" : "Leave", role: .destructive) { Task { await people.leaveGroup(group.id); onBack() } }
        }
        .confirmationDialog(isID ? "Hapus grup untuk semua orang?" : "Delete the group for everyone?", isPresented: $confirmDelete) {
            Button(isID ? "Hapus" : "Delete", role: .destructive) { Task { await people.deleteGroup(group.id); onBack() } }
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            PeopleIconButton(palette: palette, icon: "chevron.left", help: isID ? "Kembali" : "Back", action: onBack)
            GroupBadge(name: group.name, emoji: group.emoji, color: group.color, size: 26, avatarURL: group.avatarURL)
            if renaming {
                PeopleField(palette: palette, placeholder: isID ? "Nama grup" : "Group name", text: $renameText) { saveRename() }
                PeopleButton(palette: palette, title: isID ? "Simpan" : "Save", kind: .primary, action: saveRename)
            } else {
                Text(group.name).font(.system(size: 13, weight: .bold)).foregroundStyle(palette.foreground).lineLimit(1)
                PeopleIconButton(palette: palette, icon: "pencil", help: isID ? "Ganti nama" : "Rename") { renameText = group.name; renaming = true }
                Spacer()
                PeopleButton(palette: palette, title: "Chat", icon: "bubble.left.and.bubble.right.fill", kind: .primary) {
                    Task { await people.open(.group(group.id)) }
                }
            }
        }
    }

    private func saveRename() {
        let name = renameText
        Task { error = await people.renameGroup(group.id, to: name); if error == nil { renaming = false } }
    }

    // MARK: Voice room

    private var voice: some View {
        let room = people.calls.room
        let here = room.groupId == group.id
        return PeopleSection(palette: palette, title: isID ? "Voice · belajar bareng" : "Voice · study together") {
            HStack(spacing: 6) {
                if here {
                    ForEach(room.members, id: \.self) { id in
                        PeopleAvatar(profile: people.profile(for: id), size: 24, speaking: people.calls.isSpeaking(id))
                            .help(people.displayName(id))
                    }
                    Text("\(room.members.count)/6").font(.system(size: 10)).foregroundStyle(palette.text3)
                    Spacer()
                    PeopleIconButton(palette: palette, icon: room.muted ? "mic.slash.fill" : "mic.fill", help: isID ? "Bisukan" : "Mute", tint: room.muted ? ThemePalette.danger : nil) { people.calls.toggleRoomMute() }
                    PeopleIconButton(palette: palette, icon: room.deafened ? "speaker.slash.fill" : "speaker.wave.2.fill", help: isID ? "Tulikan" : "Deafen", tint: room.deafened ? ThemePalette.danger : nil) { people.calls.toggleRoomDeafen() }
                    PeopleButton(palette: palette, title: isID ? "Keluar" : "Leave", kind: .danger) { people.calls.leaveRoom() }
                } else {
                    Text(isID ? "Masuk voice untuk belajar bareng (maks 6)." : "Hop into voice to study together (max 6).")
                        .font(.system(size: 10.5)).foregroundStyle(palette.text2)
                    Spacer()
                    PeopleButton(palette: palette, title: isID ? "Gabung voice" : "Join voice", icon: "waveform", kind: .primary,
                                 busy: room.joining, disabled: people.calls.isBusy) {
                        Task { await people.calls.joinRoom(group.id) }
                    }
                }
            }
            if let e = room.error, here || room.groupId == nil { Text(e).font(.system(size: 10)).foregroundStyle(palette.dangerColor) }
        }
    }

    // MARK: Members

    private var members: some View {
        PeopleSection(palette: palette, title: (isID ? "Anggota" : "Members") + " · \(group.members.count)") {
            ForEach(group.members) { m in
                let p = social.studyPresences[m.id]
                HStack(spacing: 7) {
                    PeopleAvatar(profile: m, size: 24, presence: m.effectivePresence(), speaking: people.calls.isSpeaking(m.id))
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 4) {
                            Text(m.id == people.myId ? (isID ? "Kamu" : "You") : m.effectiveDisplayName)
                                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(palette.foreground)
                            if m.id == group.owner { Text(isID ? "pemilik" : "owner").font(.system(size: 9)).foregroundStyle(palette.text3) }
                        }
                        StudyStatusLine(palette: palette, isID: isID, presence: p, profileState: m.effectivePresence())
                    }
                    Spacer()
                    let today = max(people.todayMinutes(userId: m.id), p?.todayMinutes ?? 0)
                    if today > 0 { Text(PeopleText.minutes(today)).font(.system(size: 10, weight: .medium)).foregroundStyle(palette.text2) }
                    if m.id != people.myId, p?.state.lowercased() != "studying" {
                        PeopleIconButton(palette: palette, icon: "hand.wave", help: isID ? "Colek untuk belajar" : "Nudge to study") {
                            Task { error = await people.nudge(m.id, in: group.id) }
                        }
                    }
                    if isOwner, m.id != people.myId {
                        Menu {
                            Button(isID ? "Keluarkan dari grup" : "Remove from group", role: .destructive) { Task { await people.removeMember(m.id, from: group.id) } }
                        } label: { Image(systemName: "ellipsis").font(.system(size: 10)) }
                            .menuStyle(.borderlessButton).frame(width: 22)
                    }
                }
            }
            if !group.invitedIds.isEmpty {
                Text((isID ? "Diundang: " : "Invited: ") + "\(group.invitedIds.count)").font(.system(size: 10)).foregroundStyle(palette.text3)
            }
            HStack(spacing: 6) {
                PeopleField(palette: palette, prefix: "@", placeholder: isID ? "Undang lewat username" : "Invite by username", text: $inviteName) { sendInvite() }
                PeopleButton(palette: palette, title: isID ? "Undang" : "Invite", disabled: inviteName.isEmpty, action: sendInvite)
            }
        }
    }

    private func sendInvite() {
        let name = inviteName
        Task {
            error = await people.invite(username: name, to: group.id)
            if error == nil { inviteName = ""; people.clearNotices() }
        }
    }

    // MARK: Goal

    private var goal: some View {
        PeopleSection(palette: palette, title: isID ? "Target belajar" : "Study goal") {
            if editingGoal {
                Stepper(value: $goalMinutes, in: 15...600, step: 15) {
                    Text((isID ? "Per hari: " : "A day: ") + PeopleText.minutes(goalMinutes)).font(.system(size: 11)).foregroundStyle(palette.foreground)
                }
                Stepper(value: $goalDays, in: 1...7) {
                    Text((isID ? "Hari per minggu: " : "Days a week: ") + "\(goalDays)").font(.system(size: 11)).foregroundStyle(palette.foreground)
                }
                HStack {
                    PeopleButton(palette: palette, title: isID ? "Simpan" : "Save", kind: .primary) {
                        let m = goalMinutes, d = goalDays
                        Task { error = await people.setGroupGoal(group.id, minutes: m, days: d); editingGoal = false }
                    }
                    if group.goalMinutes != nil {
                        PeopleButton(palette: palette, title: isID ? "Hapus target" : "Remove goal", kind: .danger) {
                            Task { error = await people.setGroupGoal(group.id, minutes: nil, days: nil); editingGoal = false }
                        }
                    }
                    PeopleButton(palette: palette, title: isID ? "Batal" : "Cancel") { editingGoal = false }
                }
            } else if let gm = group.goalMinutes, gm > 0 {
                let days = group.goalDays ?? 7
                Text((isID ? "Target: \(PeopleText.minutes(gm)) sehari, \(days) hari seminggu" : "Goal: \(PeopleText.minutes(gm)) a day, \(days) days a week"))
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.foreground)
                ForEach(group.members) { m in
                    let today = people.todayMinutes(userId: m.id)
                    let pct = min(100, today * 100 / max(1, gm))
                    HStack(spacing: 6) {
                        Text(m.id == people.myId ? (isID ? "Kamu" : "You") : m.effectiveDisplayName).font(.system(size: 10)).foregroundStyle(palette.text2).frame(width: 80, alignment: .leading).lineLimit(1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(palette.pressed)
                                Capsule().fill(Color(hex: group.color)).frame(width: geo.size.width * CGFloat(pct) / 100)
                            }
                        }
                        .frame(height: 5)
                        Text("\(pct)%").font(.system(size: 9.5)).foregroundStyle(palette.text3).frame(width: 32, alignment: .trailing)
                        Text("\(people.goalDaysMet(userId: m.id, goalMinutes: gm))/7").font(.system(size: 9.5)).foregroundStyle(palette.text3).frame(width: 26, alignment: .trailing)
                    }
                }
                Text(isID ? "% dari target hari ini · hari tercapai dalam 7 hari" : "% of today's goal · days met in the last 7")
                    .font(.system(size: 9)).foregroundStyle(palette.text3)
                PeopleButton(palette: palette, title: isID ? "Ubah target" : "Edit goal") { beginGoalEdit() }
            } else {
                HStack {
                    Text(isID ? "Belum ada target bersama." : "No shared goal yet.").font(.system(size: 10.5)).foregroundStyle(palette.text2)
                    Spacer()
                    PeopleButton(palette: palette, title: isID ? "Atur target" : "Set a goal", action: beginGoalEdit)
                }
            }
        }
    }

    private func beginGoalEdit() {
        goalMinutes = group.goalMinutes ?? 60
        goalDays = group.goalDays ?? 5
        editingGoal = true
    }

    // MARK: Invite code

    private var inviteCode: some View {
        PeopleSection(palette: palette, title: isID ? "Kode undangan" : "Invite code") {
            if let code = group.inviteCode, !code.isEmpty {
                HStack(spacing: 6) {
                    Text(code).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(palette.foreground).textSelection(.enabled)
                    Spacer()
                    PeopleButton(palette: palette, title: copied ? (isID ? "Tersalin" : "Copied") : (isID ? "Salin" : "Copy"), icon: copied ? "checkmark" : "doc.on.doc") {
                        copy(code)
                    }
                    PeopleButton(palette: palette, title: isID ? "Salin link" : "Copy link", icon: "link") {
                        copy(group.inviteLink ?? "dynamicisland://join/\(code)")
                    }
                    PeopleButton(palette: palette, title: isID ? "Kode baru" : "New code", icon: "arrow.triangle.2.circlepath") {
                        Task { error = await people.resetInviteCode(group.id) }
                    }
                }
                Text(isID ? "Siapa pun yang punya kode ini bisa bergabung. Buat kode baru untuk mematikan yang lama."
                          : "Anyone with this code can join. Make a new code to switch the old one off.")
                    .font(.system(size: 9.5)).foregroundStyle(palette.text3)
            } else {
                HStack {
                    Text(isID ? "Belum ada kode." : "No code yet.").font(.system(size: 10.5)).foregroundStyle(palette.text2)
                    Spacer()
                    PeopleButton(palette: palette, title: isID ? "Buat kode" : "Generate code") { Task { error = await people.resetInviteCode(group.id) } }
                }
            }
        }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        copied = true
        Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
    }

    // MARK: Manage

    private var danger: some View {
        PeopleSection(palette: palette, title: isID ? "Kelola" : "Manage") {
            HStack(spacing: 6) {
                ForEach(LumiSettings.accentSwatches, id: \.self) { hex in
                    Circle().fill(Color(hex: hex)).frame(width: 16, height: 16)
                        .overlay(Circle().stroke(palette.foreground, lineWidth: group.color.lowercased() == hex ? 2 : 0))
                        .onTapGesture { Task { error = await people.setGroupColor(group.id, color: hex) } }
                }
            }
            HStack {
                PeopleButton(palette: palette, title: isID ? "Keluar grup" : "Leave group", kind: .danger) { confirmLeave = true }
                if isOwner {
                    PeopleButton(palette: palette, title: isID ? "Hapus grup" : "Delete group", kind: .danger) { confirmDelete = true }
                }
            }
        }
    }
}

// MARK: - Bits

struct GroupBadge: View {
    let name: String
    let emoji: String
    let color: String
    var size: CGFloat = 26
    var avatarURL: URL? = nil

    var body: some View {
        PeopleAvatar(profile: SocialProfile(id: "g", username: "", displayName: name, avatarEmoji: emoji.isEmpty ? nil : emoji,
                                            avatarColor: color, avatarURL: avatarURL), size: size)
    }
}

struct FlowChips: View {
    let items: [(String, String)]
    let selected: Set<String>
    let palette: ThemePalette
    let toggle: (String) -> Void

    var body: some View {
        let rows = stride(from: 0, to: items.count, by: 3).map { Array(items[$0..<min($0 + 3, items.count)]) }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 4) {
                    ForEach(rows[r], id: \.0) { item in
                        let on = selected.contains(item.0)
                        Button { toggle(item.0) } label: {
                            Text(item.1).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                                .foregroundStyle(on ? palette.onAccent : palette.foreground)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(on ? palette.accent : palette.raised))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
