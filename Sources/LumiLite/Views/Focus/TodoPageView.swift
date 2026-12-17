import AppKit
import LumiLiteCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - To-do (Lumi `LF`)

public struct TodoTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var newTitle = ""
    @State private var newDue: DueDateParseResult?
    @State private var newGroupID: UUID?
    @State private var showNewDuePicker = false
    @State private var expandedIDs: Set<UUID> = []
    @State private var editingTitleID: UUID?
    @State private var editingTitleText = ""
    @State private var editingGroupID: UUID?
    @State private var editingGroupText = ""
    @State private var creatingGroup = false
    @State private var newGroupName = ""
    @State private var selectedID: UUID?
    @State private var dropTargetID: String?
    @State private var attachTargetID: UUID?
    @State private var dueEditorID: UUID?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case add, title, group, newGroup, notes(UUID) }

    public init(viewModel: NotchViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    private var store: TodoStore { viewModel.todoStore }
    private var lang: AppLanguage { viewModel.settings.language }
    private var isID: Bool { lang.isID }

    public var body: some View {
        VStack(spacing: 7) {
            addRow
            filterRow
            if store.items.isEmpty && !creatingGroup && store.groups.isEmpty {
                FocusEmptyState(
                    title: isID ? "Tidak ada tugas" : "Nothing to do",
                    subtitle: isID ? "Tambahkan tugas pertama di atas." : "Add the first task above.",
                    systemImage: "checkmark.circle",
                    palette: palette,
                    actionTitle: isID ? "Tambah tugas pertama" : "Add the first task",
                    action: { focusedField = .add }
                )
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) { undoOverlay }
        .background(hiddenShortcuts)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow], phases: .down) { press in
            // "Use the up and down arrow keys" (⌥ moves the selected task).
            guard focusedField == nil, let id = selectedID else { return .ignored }
            if press.modifiers.contains(.option) {
                press.key == .upArrow ? store.moveUp(id: id) : store.moveDown(id: id)
                return .handled
            }
            return .ignored
        }
    }

    // MARK: Add row

    private var addRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                TextField(isID ? "Tambah tugas" : "Add a task", text: $newTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.foreground)
                    .focused($focusedField, equals: .add)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                    .onSubmit(addTask)

                FocusIconButton(systemImage: newDue == nil ? "calendar.badge.plus" : "calendar.badge.clock",
                                help: isID ? "Tenggat" : "Due date", palette: palette, size: 26, isOn: newDue != nil) {
                    showNewDuePicker.toggle()
                }
                .popover(isPresented: $showNewDuePicker, arrowEdge: .bottom) {
                    DuePickerView(initial: newDue, language: lang, palette: palette) { result in
                        newDue = result
                        showNewDuePicker = false
                    }
                }

                if !store.groups.isEmpty {
                    Menu {
                        Button(isID ? "Tanpa grup" : "No group") { newGroupID = nil }
                        ForEach(store.groups) { g in Button(g.name) { newGroupID = g.id } }
                    } label: {
                        Image(systemName: newGroupID == nil ? "folder" : "folder.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.text2)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 26)
                    .help(isID ? "Grup" : "Group")
                }

                Button(action: addTask) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(palette.accent))
                }
                .buttonStyle(.plain)
                .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if newDue != nil || newGroupID != nil {
                HStack(spacing: 5) {
                    if let due = newDue {
                        FocusChip(title: DueDateFormatter.chip(due.date, hasTime: due.hasTime, now: viewModel.currentMinuteDate, language: lang),
                                  systemImage: "clock", palette: palette) { showNewDuePicker = true }
                        FocusIconButton(systemImage: "xmark", help: isID ? "Hapus tenggat" : "Clear due", palette: palette, size: 18) { newDue = nil }
                    }
                    if let gid = newGroupID, let g = store.group(id: gid) {
                        FocusChip(title: g.name, systemImage: "folder", palette: palette) { newGroupID = nil }
                    }
                }
            }
        }
    }

    private func addTask() {
        guard store.add(title: newTitle, dueDate: newDue?.date, dueHasTime: newDue?.hasTime ?? true, groupID: newGroupID) != nil else { return }
        newTitle = ""
        newDue = nil
        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
    }

    // MARK: Filter row

    private var filterRow: some View {
        HStack(spacing: 5) {
            ForEach(TodoFilter.allCases) { f in
                FocusChip(title: f.title(language: lang), isOn: store.filter == f, palette: palette) { store.filter = f }
            }
            if !store.groups.isEmpty {
                Menu {
                    Button(isID ? "Semua grup" : "All groups") { store.groupFilter = nil }
                    Button(isID ? "Tanpa grup" : "Ungrouped") { store.groupFilter = TodoStore.ungroupedFilterID }
                    Divider()
                    ForEach(store.groups) { g in Button(g.name) { store.groupFilter = g.id } }
                } label: {
                    Text(groupFilterTitle).font(.system(size: 10.5, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            Spacer(minLength: 4)
            let all = store.progress(groupID: nil, all: true)
            Text(isID ? "\(all.done) dari \(all.total) selesai" : "\(all.done) of \(all.total) done")
                .font(.system(size: 10.5))
                .foregroundStyle(palette.text3)
                .monospacedDigit()
            Menu {
                Button(isID ? "Grup baru" : "New group") {
                    creatingGroup = true
                    focusedField = .newGroup
                }
                Button(isID ? "Hapus yang selesai" : "Clear done") { store.clearCompleted() }
                    .disabled(store.doneCount == 0)
                Button(isID ? "Urungkan" : "Undo") { store.undo() }
                    .disabled(!store.canUndo)
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 12)).foregroundStyle(palette.text2)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var groupFilterTitle: String {
        guard let gf = store.groupFilter else { return isID ? "Semua grup" : "All groups" }
        if gf == TodoStore.ungroupedFilterID { return isID ? "Tanpa grup" : "Ungrouped" }
        return store.group(id: gf)?.name ?? (isID ? "Semua grup" : "All groups")
    }

    // MARK: List

    private var list: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 5) {
                if creatingGroup { newGroupRow }

                if store.showsUngrouped {
                    let loose = store.visibleItems(groupID: nil)
                    if !store.groups.isEmpty {
                        ungroupedDropZone(isEmpty: loose.isEmpty)
                    }
                    ForEach(loose) { item in row(item) }
                }

                ForEach(store.visibleGroups) { group in
                    groupHeader(group)
                    if !group.isHidden {
                        let items = store.visibleItems(groupID: group.id)
                        if items.isEmpty {
                            Text(isID ? "Seret tugas ke sini" : "Drag tasks here")
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.text3)
                                .padding(.leading, 26)
                                .padding(.vertical, 3)
                        }
                        ForEach(items) { item in row(item).padding(.leading, 10) }
                    }
                }
            }
            .padding(.bottom, 36)
        }
    }

    private var newGroupRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.badge.plus").font(.system(size: 11)).foregroundStyle(palette.text2)
            TextField(isID ? "Nama grup" : "Group name", text: $newGroupName)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .focused($focusedField, equals: .newGroup)
                .onSubmit(commitNewGroup)
            Button(isID ? "Buat" : "Create", action: commitNewGroup)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.legibleAccent)
            Button {
                creatingGroup = false
                newGroupName = ""
            } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.text3)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
    }

    private func commitNewGroup() {
        if store.createGroup(name: newGroupName) != nil {
            newGroupName = ""
            creatingGroup = false
        }
    }

    private func ungroupedDropZone(isEmpty: Bool) -> some View {
        let targeted = dropTargetID == "ungrouped"
        return Text(isID ? "Lepas di sini untuk mengeluarkannya dari grup" : "Drop here to take it out of the group")
            .font(.system(size: 10))
            .foregroundStyle(targeted ? palette.legibleAccent : palette.text3)
            .frame(maxWidth: .infinity, minHeight: targeted || isEmpty ? 22 : 10)
            .opacity(targeted || isEmpty ? 1 : 0.0001)
            .background(RoundedRectangle(cornerRadius: 7).strokeBorder(targeted ? palette.accent : .clear, style: StrokeStyle(lineWidth: 1, dash: [3])))
            .onDrop(of: [.plainText], isTargeted: Binding(get: { targeted }, set: { dropTargetID = $0 ? "ungrouped" : nil })) { providers in
                loadTaskID(providers) { id in store.moveToGroup(id: id, groupID: nil) }
            }
    }

    private func groupHeader(_ group: TodoGroup) -> some View {
        let p = store.progress(groupID: group.id)
        let targeted = dropTargetID == "group:\(group.id)"
        return HStack(spacing: 6) {
            Button { store.toggleGroupHidden(id: group.id) } label: {
                Image(systemName: group.isHidden ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(palette.text2)
                    .frame(width: 14)
            }
            .buttonStyle(.plain)
            .help(group.isHidden ? (isID ? "Tampilkan grup" : "Show group") : (isID ? "Sembunyikan grup" : "Hide group"))

            if editingGroupID == group.id {
                TextField(isID ? "Nama grup" : "Group name", text: $editingGroupText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .bold))
                    .focused($focusedField, equals: .group)
                    .onSubmit {
                        store.renameGroup(id: group.id, to: editingGroupText)
                        editingGroupID = nil
                    }
            } else {
                Text(group.name)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                    .onTapGesture(count: 2) { beginRenameGroup(group) }
                if group.isAuto {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 8.5)).foregroundStyle(palette.text3)
                }
            }
            Text(isID ? "\(p.done) dari \(p.total) selesai" : "\(p.done) of \(p.total) done")
                .font(.system(size: 10))
                .foregroundStyle(palette.text3)
                .monospacedDigit()
            Spacer(minLength: 4)
            Menu {
                Button(isID ? "Ganti nama" : "Rename") { beginRenameGroup(group) }
                Button(group.isHidden ? (isID ? "Tampilkan grup" : "Show group") : (isID ? "Sembunyikan grup" : "Hide group")) {
                    store.toggleGroupHidden(id: group.id)
                }
                if let idx = store.groups.firstIndex(where: { $0.id == group.id }) {
                    Button(isID ? "Naikkan grup" : "Move group up") { store.moveGroup(id: group.id, to: idx - 1) }.disabled(idx == 0)
                    Button(isID ? "Turunkan grup" : "Move group down") { store.moveGroup(id: group.id, to: idx + 1) }.disabled(idx == store.groups.count - 1)
                }
                Divider()
                Button(isID ? "Hapus grup (tugasnya tetap ada)" : "Remove the group (its tasks are kept)", role: .destructive) {
                    store.removeGroup(id: group.id)
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 11)).foregroundStyle(palette.text3)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(targeted ? palette.pressed : .clear))
        .padding(.top, 4)
        .onDrop(of: [.plainText], isTargeted: Binding(get: { targeted }, set: { dropTargetID = $0 ? "group:\(group.id)" : nil })) { providers in
            loadTaskID(providers) { id in store.moveToGroup(id: id, groupID: group.id) }
        }
    }

    private func beginRenameGroup(_ group: TodoGroup) {
        editingGroupID = group.id
        editingGroupText = group.name
        focusedField = .group
    }

    // MARK: Row

    private func row(_ item: TodoItem) -> some View {
        let expanded = expandedIDs.contains(item.id)
        let now = viewModel.currentMinuteDate
        let working = FocusExtras.shared.isWorking(on: item, viewModel: viewModel)
        let reorderTarget = dropTargetID == "item:\(item.id)"
        let attachTarget = attachTargetID == item.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 9))
                    .foregroundStyle(selectedID == item.id ? palette.legibleAccent : palette.text3)
                    .frame(width: 10)
                    .help(isID ? "Seret untuk mengurutkan · ⌥↑/⌥↓" : "Drag to reorder · Use the up and down arrow keys with ⌥")
                    .onTapGesture { selectedID = selectedID == item.id ? nil : item.id }

                Button {
                    store.toggle(id: item.id)
                    viewModel.soundPlayer.play(item.isDone ? .toggle : .done, settings: viewModel.settings)
                } label: {
                    Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(item.isDone ? palette.legibleAccent : palette.text3)
                }
                .buttonStyle(.plain)
                .help(isID ? "Tandai “\(item.title)” selesai" : "Mark “\(item.title)” as done")

                VStack(alignment: .leading, spacing: 2) {
                    if editingTitleID == item.id {
                        TextField("", text: $editingTitleText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .focused($focusedField, equals: .title)
                            .onSubmit { commitTitle(item.id) }
                            .onExitCommand { editingTitleID = nil }
                    } else {
                        Text(item.title)
                            .font(.system(size: 12))
                            .strikethrough(item.isDone)
                            .foregroundStyle(item.isDone ? palette.text3 : palette.foreground)
                            .lineLimit(expanded ? 3 : 1)
                            .onTapGesture(count: 2) {
                                editingTitleID = item.id
                                editingTitleText = item.title
                                focusedField = .title
                            }
                    }
                    metaLine(item, now: now, working: working)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    if expanded { expandedIDs.remove(item.id) } else { expandedIDs.insert(item.id) }
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(palette.text3)
                }
                .buttonStyle(.plain)
                .help(expanded ? (isID ? "Sembunyikan detail" : "Hide details") : (isID ? "Tampilkan detail" : "Show details"))

                Button { store.remove(id: item.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(palette.text3)
                }
                .buttonStyle(.plain)
                .help(isID ? "Hapus" : "Delete")
            }

            if expanded { details(item) }

            if attachTarget {
                Text(isID ? "Lepas untuk melampirkan ke tugas ini" : "Release to attach to this task")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.legibleAccent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(working ? palette.accent.opacity(0.16) : palette.raised))
        .overlay(alignment: .top) {
            if reorderTarget { Capsule().fill(palette.accent).frame(height: 2).offset(y: -3) }
        }
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(attachTarget ? palette.accent : (selectedID == item.id ? palette.rim : .clear), lineWidth: 1))
        .onDrag { NSItemProvider(object: item.id.uuidString as NSString) }
        .onDrop(of: [.fileURL, .plainText], delegate: RowDropDelegate(
            id: item.id,
            attachTarget: $attachTargetID,
            reorderTarget: $dropTargetID,
            perform: { providers in handleRowDrop(providers, onto: item) }
        ))
    }

    @ViewBuilder
    private func metaLine(_ item: TodoItem, now: Date, working: Bool) -> some View {
        let hasMeta = item.dueDate != nil || !item.attachments.isEmpty || working || (!item.notes.isEmpty && !expandedIDs.contains(item.id))
        if hasMeta {
            HStack(spacing: 6) {
                if working {
                    Label(isID ? "Sedang dikerjakan" : "Working on it now", systemImage: "timer")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.legibleAccent)
                }
                if let due = item.dueDate {
                    let overdue = item.isOverdue(now: now)
                    Label(DueDateFormatter.chip(due, hasTime: item.dueHasTime, now: now, language: lang), systemImage: "clock")
                        .font(.system(size: 9.5, weight: overdue ? .semibold : .regular))
                        .foregroundStyle(overdue ? palette.dangerColor : palette.text2)
                }
                if !item.attachments.isEmpty {
                    Label("\(item.attachments.count)", systemImage: "paperclip")
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.text2)
                }
                if !item.notes.isEmpty && !expandedIDs.contains(item.id) {
                    Text(item.notes.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.text3)
                        .lineLimit(1)
                }
            }
        }
    }

    private func details(_ item: TodoItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(isID ? "Deskripsi (opsional)" : "Description (optional)", text: Binding(
                get: { store.item(id: item.id)?.notes ?? "" },
                set: { store.setNotes(id: item.id, $0) }
            ), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 11))
                .lineLimit(1...5)
                .focused($focusedField, equals: .notes(item.id))
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(palette.pressed.opacity(0.6)))

            HStack(spacing: 5) {
                FocusChip(title: item.dueDate.map { DueDateFormatter.chip($0, hasTime: item.dueHasTime, now: viewModel.currentMinuteDate, language: lang) }
                          ?? (isID ? "Atur tenggat" : "Set due date"),
                          systemImage: "calendar", palette: palette) { dueEditorID = item.id }
                    .popover(isPresented: Binding(get: { dueEditorID == item.id }, set: { if !$0 { dueEditorID = nil } }), arrowEdge: .bottom) {
                        DuePickerView(initial: item.dueDate.map { DueDateParseResult(date: $0, hasTime: item.dueHasTime) },
                                      language: lang, palette: palette) { result in
                            store.setDue(id: item.id, date: result?.date, hasTime: result?.hasTime ?? true)
                            dueEditorID = nil
                        }
                    }
                if item.dueDate != nil {
                    FocusIconButton(systemImage: "minus", help: "−15 min", palette: palette, size: 20) { store.nudgeDue(id: item.id, minutes: -15) }
                    FocusIconButton(systemImage: "plus", help: "+15 min", palette: palette, size: 20) { store.nudgeDue(id: item.id, minutes: 15) }
                }
                Menu {
                    Button(isID ? "Tanpa grup" : "No group") { store.moveToGroup(id: item.id, groupID: nil) }
                    ForEach(store.groups) { g in Button(g.name) { store.moveToGroup(id: item.id, groupID: g.id) } }
                    Divider()
                    Button(isID ? "Grup baru…" : "New group…") {
                        if let gid = store.createGroup(name: isID ? "Grup baru" : "New group") {
                            store.moveToGroup(id: item.id, groupID: gid)
                            if let g = store.group(id: gid) { beginRenameGroup(g) }
                        }
                    }
                } label: {
                    Label(item.groupID.flatMap { store.group(id: $0)?.name } ?? (isID ? "Grup" : "Group"), systemImage: "folder")
                        .font(.system(size: 10.5))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer(minLength: 0)
            }

            ForEach(item.attachments) { a in
                HStack(spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: a.path))
                        .resizable()
                        .frame(width: 14, height: 14)
                    Button(a.name) { NSWorkspace.shared.open(a.url) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                    Spacer()
                    Button { store.removeAttachment(a.id, from: item.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 8.5)).foregroundStyle(palette.text3)
                    }
                    .buttonStyle(.plain)
                }
            }

            if !item.isDone {
                Button {
                    FocusExtras.shared.startFocus(on: item, viewModel: viewModel)
                } label: {
                    Label(isID ? "Mulai kerjakan \(item.title)" : "Start working on \(item.title)", systemImage: "play.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.accent))
                }
                .buttonStyle(.plain)
                .help(isID ? "Mulai sesi fokus" : "Start a focus session")
            }
        }
        .padding(.leading, 28)
    }

    private func commitTitle(_ id: UUID) {
        store.rename(id: id, to: editingTitleText)
        editingTitleID = nil
    }

    // MARK: Drag & drop

    private func handleRowDrop(_ providers: [NSItemProvider], onto target: TodoItem) -> Bool {
        if let fileProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            _ = fileProvider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in store.attach(path: url.path, to: target.id) }
            }
            return true
        }
        return loadTaskID(providers) { id in
            guard id != target.id, let index = store.items.filter({ $0.groupID == target.groupID }).firstIndex(where: { $0.id == target.id }) else { return }
            let moving = store.item(id: id)
            var insertAt = index
            if moving?.groupID == target.groupID,
               let from = store.items.filter({ $0.groupID == target.groupID }).firstIndex(where: { $0.id == id }), from < index {
                insertAt -= 1
            }
            store.move(id: id, toGroup: target.groupID, at: insertAt)
        }
    }

    @discardableResult
    private func loadTaskID(_ providers: [NSItemProvider], perform: @escaping @MainActor (UUID) -> Void) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { value, _ in
            guard let raw = value as? String, let id = UUID(uuidString: raw) else { return }
            Task { @MainActor in perform(id) }
        }
        return true
    }

    // MARK: Undo

    @ViewBuilder
    private var undoOverlay: some View {
        if let entry = store.lastUndo {
            UndoToast(message: entry.message(language: lang), undoTitle: isID ? "Urungkan" : "Undo", palette: palette,
                      onUndo: { store.undo() }, onDismiss: { store.dismissUndo() })
                .padding(.bottom, 2)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// ⌘Z while the To-do page is focused and no text field is editing (text fields keep their own undo).
    private var hiddenShortcuts: some View {
        Button("") { store.undo() }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!store.canUndo || focusedField != nil)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
}

/// One delegate per row: files attach ("Release to attach to this task"), task ids reorder.
private struct RowDropDelegate: DropDelegate {
    let id: UUID
    @Binding var attachTarget: UUID?
    @Binding var reorderTarget: String?
    let perform: ([NSItemProvider]) -> Bool

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL, .plainText]) }

    func dropEntered(info: DropInfo) {
        if info.hasItemsConforming(to: [.fileURL]) { attachTarget = id } else { reorderTarget = "item:\(id)" }
    }

    func dropExited(info: DropInfo) { clear() }

    func performDrop(info: DropInfo) -> Bool {
        clear()
        return perform(info.itemProviders(for: [.fileURL, .plainText]))
    }

    private func clear() {
        if attachTarget == id { attachTarget = nil }
        if reorderTarget == "item:\(id)" { reorderTarget = nil }
    }
}

// MARK: - Due picker

/// Lumi due picker: typed natural language (EN + ID) with a live preview chip, presets,
/// a ±2-week calendar and a clock with ±15-minute arrows.
struct DuePickerView: View {
    let initial: DueDateParseResult?
    let language: AppLanguage
    let palette: ThemePalette
    let onCommit: (DueDateParseResult?) -> Void

    @State private var typed = ""
    @State private var picked: DueDateParseResult?

    private var isID: Bool { language.isID }
    private let parser = DueDateParser()

    var body: some View {
        let now = Date()
        let preview = typed.isEmpty ? nil : parser.parse(typed, now: now)
        VStack(alignment: .leading, spacing: 8) {
            TextField(isID ? "Ketik: “jum 17.00”, “besok jam 9”, “6 nov”" : "Type it: “fri 5pm”, “besok jam 9”, “6 nov”", text: $typed)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .onSubmit { if let preview { onCommit(preview) } }
            HStack(spacing: 6) {
                if let preview {
                    Label(DueDateFormatter.chip(preview.date, hasTime: preview.hasTime, now: now, language: language), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.green)
                    Spacer()
                    Button(isID ? "Pakai" : "Use") { onCommit(preview) }
                        .keyboardShortcut(.defaultAction)
                } else if !typed.isEmpty {
                    Text(isID ? "Belum paham, coba “besok jam 9”" : "Not sure what that is, try “tomorrow 9am”")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                ForEach(DueDatePreset.allCases) { preset in
                    Button(preset.title(language: language)) { onCommit(preset.resolve(now: now)) }
                        .font(.system(size: 11))
                }
            }

            calendarGrid(now: now)
            clockRow

            HStack {
                Button(isID ? "Hapus tenggat" : "No due date") { onCommit(nil) }
                Spacer()
                Button(isID ? "Simpan" : "Set") { onCommit(picked) }
                    .disabled(picked == nil)
            }
            .font(.system(size: 11))
        }
        .padding(12)
        .frame(width: 300)
        .onAppear { picked = initial }
    }

    private func calendarGrid(now: Date) -> some View {
        let agg = CalendarAggregator()
        let thisWeek = agg.weekDays(containing: now)
        let start = Calendar.current.date(byAdding: .day, value: -14, to: thisWeek[0])!
        let days = (0..<35).map { Calendar.current.date(byAdding: .day, value: $0, to: start)! }
        let selectedDay = picked?.date
        return VStack(spacing: 3) {
            HStack(spacing: 0) {
                ForEach(thisWeek, id: \.self) { d in
                    Text(FocusFormat.day(d, language: language, style: "EEEEE"))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(days, id: \.self) { d in
                    let isSel = selectedDay.map { Calendar.current.isDate($0, inSameDayAs: d) } ?? false
                    let isToday = Calendar.current.isDateInToday(d)
                    Button {
                        let base = picked?.date ?? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: base)
                        let date = Calendar.current.date(bySettingHour: comps.hour ?? 9, minute: comps.minute ?? 0, second: 0, of: d)!
                        picked = DueDateParseResult(date: date, hasTime: picked?.hasTime ?? false)
                    } label: {
                        Text(FocusFormat.day(d, language: language, style: "d"))
                            .font(.system(size: 10.5, weight: isToday ? .bold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 20)
                            .foregroundStyle(isSel ? palette.onAccent : (d < Calendar.current.startOfDay(for: now) ? .secondary : .primary))
                            .background(RoundedRectangle(cornerRadius: 5).fill(isSel ? palette.accent : (isToday ? palette.accent.opacity(0.15) : .clear)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var clockRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock").foregroundStyle(.secondary)
            Button { nudge(-15) } label: { Image(systemName: "chevron.left") }
                .help("−15 min")
            Text(picked.map { $0.hasTime ? FocusFormat.time($0.date, language: language) : (isID ? "Tanpa jam" : "Any time") } ?? "--:--")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .frame(minWidth: 64)
            Button { nudge(15) } label: { Image(systemName: "chevron.right") }
                .help("+15 min")
        }
        .font(.system(size: 11))
        .disabled(picked == nil)
    }

    private func nudge(_ minutes: Int) {
        guard let p = picked else { return }
        let base: Date
        if p.hasTime {
            base = p.date
        } else {
            base = Calendar.current.date(bySettingHour: DueDateParser.defaultHour, minute: 0, second: 0, of: p.date) ?? p.date
        }
        picked = DueDateParseResult(date: base.addingTimeInterval(Double(minutes) * 60), hasTime: true)
    }
}
