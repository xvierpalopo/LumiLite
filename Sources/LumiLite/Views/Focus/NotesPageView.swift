import AppKit
import LumiLiteCore
import SwiftUI

// MARK: - Notes (Lumi `RL`)

public struct NotesTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var showLabelManager = false

    public init(viewModel: NotchViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    private var store: NotesStore { viewModel.notesStore }
    private var lang: AppLanguage { viewModel.settings.language }
    private var isID: Bool { lang.isID }

    public var body: some View {
        Group {
            if let note = store.selectedNote {
                NoteEditorView(viewModel: viewModel, noteID: note.id, palette: palette, mode: .notch)
            } else {
                listView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) {
            if let deleted = store.recentlyDeleted {
                UndoToast(
                    message: isID ? "“\(deleted.note.displayTitle(language: lang))” dihapus" : "Deleted “\(deleted.note.displayTitle(language: lang))”",
                    undoTitle: isID ? "Urungkan" : "Undo",
                    palette: palette,
                    onUndo: { store.undoDelete() },
                    onDismiss: { store.clearUndo() }
                )
            }
        }
        .background {
            if store.recentlyDeleted != nil && store.selectedNote == nil {
                Button("") { store.undoDelete() }
                    .keyboardShortcut("z", modifiers: .command)
                    .opacity(0)
                    .allowsHitTesting(false)
            }
        }
    }

    private var listView: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(palette.text3)
                    TextField(isID ? "Cari catatan" : "Search notes", text: Binding(get: { store.searchQuery }, set: { store.searchQuery = $0 }))
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                    if !store.searchQuery.isEmpty {
                        Button { store.searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 10)).foregroundStyle(palette.text3)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))

                Button {
                    store.createNote()
                    viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                } label: {
                    Label(isID ? "Catatan baru" : "New note", systemImage: "square.and.pencil")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(palette.accent))
                }
                .buttonStyle(.plain)
            }

            labelFilterRow

            let notes = store.filteredNotes
            if store.notes.isEmpty {
                FocusEmptyState(
                    title: isID ? "Belum ada catatan" : "No notes yet",
                    subtitle: isID ? "Tulis apa saja. Catatan tersimpan otomatis." : "Jot something down. Notes save as you type.",
                    systemImage: "note.text",
                    palette: palette,
                    actionTitle: isID ? "Catatan baru" : "New note",
                    action: { store.createNote() }
                )
            } else if notes.isEmpty {
                FocusEmptyState(
                    title: isID ? "Tidak ada yang cocok" : "No matching notes",
                    subtitle: isID ? "Coba kata lain atau label lain." : "Try another word or label.",
                    systemImage: "magnifyingglass",
                    palette: palette
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(notes) { note in noteRow(note) }
                    }
                    .padding(.bottom, 34)
                }
            }
        }
    }

    private var labelFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                FocusChip(title: (isID ? "Semua" : "All") + " \(store.count(labelID: nil))", isOn: store.labelFilter == nil, palette: palette) {
                    store.labelFilter = nil
                }
                ForEach(store.labels) { label in
                    Button { store.labelFilter = store.labelFilter == label.id ? nil : label.id } label: {
                        HStack(spacing: 4) {
                            Circle().fill(Color(hex: label.colorHex)).frame(width: 7, height: 7)
                            Text("\(label.name) \(store.count(labelID: label.id))")
                        }
                        .font(.system(size: 10.5, weight: store.labelFilter == label.id ? .semibold : .medium))
                        .foregroundStyle(store.labelFilter == label.id ? palette.foreground : palette.text2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(store.labelFilter == label.id ? Color(hex: label.colorHex).opacity(0.3) : palette.raised))
                    }
                    .buttonStyle(.plain)
                }
                FocusIconButton(systemImage: "tag", help: isID ? "Kelola label" : "Manage labels", palette: palette, size: 22) {
                    showLabelManager = true
                }
                .popover(isPresented: $showLabelManager, arrowEdge: .bottom) {
                    NoteLabelManagerView(store: store, language: lang)
                }
            }
        }
    }

    private func noteRow(_ note: Note) -> some View {
        Button { store.select(note.id) } label: {
            HStack(alignment: .top, spacing: 8) {
                if let label = note.labelID.flatMap(store.label(id:)) {
                    Capsule().fill(Color(hex: label.colorHex)).frame(width: 3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if note.isPinned {
                            Image(systemName: "pin.fill").font(.system(size: 8.5)).foregroundStyle(palette.legibleAccent)
                        }
                        Text(note.displayTitle(language: lang))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(note.title == nil ? palette.text3 : palette.foreground)
                            .lineLimit(1)
                        if note.isFloating {
                            Image(systemName: "macwindow.on.rectangle").font(.system(size: 9)).foregroundStyle(palette.text2)
                                .help(isID ? "Melayang di desktop" : "Floating on your desktop")
                        }
                        Spacer(minLength: 4)
                        Text(note.updatedAt.formatted(.relative(presentation: .named)))
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.text3)
                    }
                    if !note.preview.isEmpty {
                        Text(note.preview)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text2)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(note.isPinned ? (isID ? "Lepas sematan" : "Unpin") : (isID ? "Sematkan" : "Pin")) { store.togglePin(id: note.id) }
            Button(note.isFloating ? (isID ? "Kembalikan ke notch" : "Attach") : (isID ? "Lepas ke desktop" : "Pop out")) {
                store.setFloating(id: note.id, !note.isFloating)
            }
            Divider()
            Button(isID ? "Hapus catatan" : "Delete the note", role: .destructive) { store.deleteNote(id: note.id) }
        }
    }
}

// MARK: - Editor (shared by the notch tab and floating panels)

struct NoteEditorView: View {
    enum Mode { case notch, floating }

    @Bindable var viewModel: NotchViewModel
    let noteID: UUID
    let palette: ThemePalette
    let mode: Mode

    @State private var confirmDelete = false
    @State var sendStatus: String?
    @State var isSendingToChat = false

    private var store: NotesStore { viewModel.notesStore }
    private var lang: AppLanguage { viewModel.settings.language }
    private var isID: Bool { lang.isID }

    var body: some View {
        if let note = store.note(id: noteID) {
            VStack(alignment: .leading, spacing: 6) {
                header(note)
                if let sendStatus {
                    Text(sendStatus)
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.text3)
                        .lineLimit(2)
                        .onTapGesture { self.sendStatus = nil }
                }
                ZStack(alignment: .topLeading) {
                    TextEditor(text: Binding(
                        get: { store.note(id: noteID)?.body ?? "" },
                        set: { newValue in
                            let old = store.note(id: noteID)?.body ?? ""
                            store.updateBody(id: noteID, newValue)
                            if sendStatus != nil { sendStatus = nil }
                            if newValue.count > old.count {
                                viewModel.soundPlayer.play(.typeKey, settings: viewModel.settings)
                            }
                        }
                    ))
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.foreground)
                    .scrollContentBackground(.hidden)
                    .padding(6)

                    if note.body.isEmpty {
                        Text(isID ? "Tulis sesuatu…" : "Jot something down…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.text3)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .allowsHitTesting(false)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))

                if mode == .notch && note.isFloating {
                    HStack(spacing: 6) {
                        Image(systemName: "macwindow.on.rectangle").font(.system(size: 10))
                        Text(isID ? "Melayang di desktop" : "Floating on your desktop")
                            .font(.system(size: 10.5, weight: .medium))
                        Spacer()
                        Button(isID ? "Tampilkan" : "Show") { FloatingNotesController.shared.bringToFront(noteID) }
                        Button(isID ? "Pasang kembali" : "Attach") { store.setFloating(id: noteID, false) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.text2)
                }
            }
        }
    }

    private func header(_ note: Note) -> some View {
        HStack(spacing: 6) {
            if mode == .notch {
                FocusIconButton(systemImage: "chevron.left", help: isID ? "Semua catatan" : "All notes", palette: palette, size: 22) {
                    store.select(nil)
                }
            }
            Menu {
                Button(isID ? "Tanpa label" : "No label") { store.setLabel(noteID: noteID, labelID: nil) }
                ForEach(store.labels) { label in
                    Button(label.name) { store.setLabel(noteID: noteID, labelID: label.id) }
                }
            } label: {
                let label = note.labelID.flatMap(store.label(id:))
                HStack(spacing: 4) {
                    Circle().fill(label.map { Color(hex: $0.colorHex) } ?? palette.text3).frame(width: 7, height: 7)
                    Text(label?.name ?? (isID ? "Label catatan" : "Note label")).font(.system(size: 10.5, weight: .medium))
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(isID ? "Label catatan" : "Note label")

            Spacer(minLength: 4)
            Text((isID ? "Diubah " : "Edited ") + note.updatedAt.formatted(.relative(presentation: .named)))
                .font(.system(size: 9.5))
                .foregroundStyle(palette.text3)
                .lineLimit(1)

            FocusIconButton(systemImage: note.isPinned ? "pin.fill" : "pin", help: note.isPinned ? (isID ? "Lepas sematan" : "Unpin") : (isID ? "Sematkan" : "Pin"),
                            palette: palette, size: 22, isOn: note.isPinned) { store.togglePin(id: noteID) }

            if mode == .floating {
                FocusIconButton(systemImage: note.keepOnTop ? "square.stack.3d.up.fill" : "square.stack.3d.up",
                                help: isID ? "Selalu di atas" : "Keep on top", palette: palette, size: 22, isOn: note.keepOnTop) {
                    store.setKeepOnTop(id: noteID, !note.keepOnTop)
                }
                FocusIconButton(systemImage: "arrow.down.right.and.arrow.up.left", help: isID ? "Pasang kembali ke notch" : "Attach",
                                palette: palette, size: 22) { store.setFloating(id: noteID, false) }
            } else {
                FocusIconButton(systemImage: note.isFloating ? "macwindow.on.rectangle" : "rectangle.portrait.and.arrow.right",
                                help: isID ? "Lepas: apungkan catatan ini di desktop" : "Pop out: float this note on your desktop",
                                palette: palette, size: 22, isOn: note.isFloating) {
                    if note.isFloating {
                        FloatingNotesController.shared.bringToFront(noteID)
                    } else {
                        store.setFloating(id: noteID, true)
                    }
                }
            }
            sendToChatMenu(note)
            FocusIconButton(systemImage: "doc.on.doc", help: isID ? "Salin catatan" : "Copy note", palette: palette, size: 22) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(note.body, forType: .string)
            }
            FocusIconButton(systemImage: "trash", help: isID ? "Hapus catatan" : "Delete the note", palette: palette, size: 22) {
                store.deleteNote(id: noteID)
            }
        }
    }
}

extension NoteEditorView {
    /// "Send note to chat": lists friends and groups; sends through `PeopleCoordinator.sendNote` (E2EE path).
    @ViewBuilder
    func sendToChatMenu(_ note: Note) -> some View {
        let people = viewModel.peopleCoordinator
        let targets = people.shareTargets
        Menu {
            if targets.isEmpty {
                Text(people.canChat
                     ? (isID ? "Belum ada teman atau grup" : "No friends or groups yet")
                     : (isID ? "Masuk ke People untuk chat" : "Sign in on People to chat"))
            } else {
                ForEach(targets) { target in
                    Button {
                        guard !isSendingToChat else { return }
                        isSendingToChat = true
                        let body = note.body
                        sendStatus = isID ? "Mengirim ke \(target.name)…" : "Sending to \(target.name)…"
                        Task { @MainActor in
                            defer { isSendingToChat = false }
                            let error = await people.sendNote(body, to: target.ref)
                            sendStatus = error ?? (isID ? "Terkirim ke \(target.name)" : "Sent to \(target.name)")
                        }
                    } label: {
                        Label(target.name, systemImage: target.isGroup ? "person.3" : "person")
                    }
                    .disabled(isSendingToChat)
                }
            }
        } label: {
            Image(systemName: "paperplane").font(.system(size: 10.5, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isSendingToChat || ChatShareTarget.message(fromNote: note.body) == nil)
        .help(isID ? "Kirim catatan ke chat" : "Send note to chat")
    }
}

// MARK: - Label manager

struct NoteLabelManagerView: View {
    let store: NotesStore
    let language: AppLanguage

    @State private var newName = ""
    @State private var newColor = NoteLabel.swatches[1]

    var body: some View {
        let isID = language.isID
        VStack(alignment: .leading, spacing: 8) {
            Text(isID ? "Label" : "Labels").font(.system(size: 12, weight: .semibold))
            ForEach(store.labels) { label in
                HStack(spacing: 6) {
                    swatchMenu(selected: label.colorHex) { store.recolorLabel(id: label.id, colorHex: $0) }
                    TextField("", text: Binding(get: { label.name }, set: { store.renameLabel(id: label.id, to: $0) }))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    Text("\(store.count(labelID: label.id))").font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
                    Button { store.deleteLabel(id: label.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help(isID ? "Hapus label (catatan tetap ada)" : "Delete label (notes are kept)")
                }
            }
            Divider()
            HStack(spacing: 6) {
                swatchMenu(selected: newColor) { newColor = $0 }
                TextField(isID ? "Label baru" : "New label", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit(add)
                Button(isID ? "Tambah" : "Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(12)
        .frame(width: 270)
    }

    private func add() {
        if store.addLabel(name: newName, colorHex: newColor) != nil { newName = "" }
    }

    private func swatchMenu(selected: String, onPick: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(NoteLabel.swatches, id: \.self) { hex in
                Button { onPick(hex) } label: { Text(hex == selected ? "● \(hex)" : hex) }
            }
        } label: {
            Circle().fill(Color(hex: selected)).frame(width: 12, height: 12)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 20)
    }
}

// MARK: - Floating panel content

struct FloatingNoteView: View {
    @Bindable var viewModel: NotchViewModel
    let noteID: UUID
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = ThemePalette.resolve(settings: viewModel.settings, accent: viewModel.effectiveAccentColor, systemColorScheme: colorScheme)
        let lang = viewModel.settings.language
        let isID = lang.isID
        NoteEditorView(viewModel: viewModel, noteID: noteID, palette: palette, mode: .floating)
            .padding(.horizontal, 10)
            .padding(.top, 26) // under the transparent title bar
            .padding(.bottom, 10)
            .frame(minWidth: FloatingNoteFrame.minWidth, minHeight: FloatingNoteFrame.minHeight)
            .overlay(alignment: .bottom) {
                if let deleted = viewModel.notesStore.recentlyDeleted, deleted.note.id == noteID {
                    UndoToast(
                        message: isID ? "“\(deleted.note.displayTitle(language: lang))” dihapus" : "Deleted “\(deleted.note.displayTitle(language: lang))”",
                        undoTitle: isID ? "Urungkan" : "Undo",
                        palette: palette,
                        onUndo: { viewModel.notesStore.undoDelete() },
                        onDismiss: { viewModel.notesStore.clearUndo() }
                    )
                    .padding(.bottom, 8)
                }
            }
            .background {
                if viewModel.settings.theme == .glass {
                    LiquidGlassBackdropView(isLight: palette.isLight)
                } else {
                    (palette.isLight ? Color(hex: "#f6f6f8") : Color(hex: "#111216")).opacity(0.97)
                }
            }
    }
}
