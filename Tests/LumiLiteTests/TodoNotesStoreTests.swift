import Foundation
import Testing
@testable import LumiLiteCore

private func freshDefaults() -> UserDefaults {
    let name = "test.focus.\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    d.removePersistentDomain(forName: name)
    return d
}

@Suite("TodoStore")
@MainActor
struct TodoStoreTests {
    @Test("Legacy v1 JSON still decodes")
    func legacyDecode() throws {
        let d = freshDefaults()
        let legacy = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"Old","isDone":true,"createdAt":0}]"#
        d.set(Data(legacy.utf8), forKey: TodoStore.storageKey)
        let store = TodoStore(userDefaults: d)
        #expect(store.items.count == 1)
        #expect(store.items[0].title == "Old")
        #expect(store.items[0].isDone)
        #expect(store.items[0].groupID == nil)
        #expect(store.items[0].notes.isEmpty)
    }

    @Test("Reorder within group persists and survives reload")
    func reorderPersists() {
        let d = freshDefaults()
        let store = TodoStore(userDefaults: d)
        let c = store.add(title: "C")!
        let b = store.add(title: "B")!
        let a = store.add(title: "A")!
        #expect(store.items.map(\.title) == ["A", "B", "C"])

        store.move(id: a, toGroup: nil, at: 2)
        #expect(store.items.map(\.title) == ["B", "C", "A"])
        store.moveUp(id: a)
        #expect(store.items.map(\.title) == ["B", "A", "C"])
        store.moveDown(id: b)
        #expect(store.items.map(\.title) == ["A", "B", "C"])
        store.moveUp(id: a) // already first: no-op
        #expect(store.items.map(\.title) == ["A", "B", "C"])
        _ = c

        let reloaded = TodoStore(userDefaults: d)
        #expect(reloaded.items.map(\.title) == ["A", "B", "C"])
    }

    @Test("Groups: create, move in/out, hide, rename, remove keeps tasks, reorder groups")
    func groups() {
        let d = freshDefaults()
        let store = TodoStore(userDefaults: d)
        let g1 = store.createGroup(name: "Kuliah")!
        let g2 = store.createGroup(name: "Rumah")!
        let t1 = store.add(title: "Laprak", groupID: g1)!
        let t2 = store.add(title: "Cuci", groupID: g2)!
        let t3 = store.add(title: "Loose")!

        #expect(store.visibleItems(groupID: g1).map(\.id) == [t1])
        store.moveToGroup(id: t3, groupID: g1)
        #expect(store.visibleItems(groupID: g1).map(\.id) == [t1, t3])
        store.move(id: t3, toGroup: g1, at: 0)
        #expect(store.visibleItems(groupID: g1).map(\.id) == [t3, t1])
        store.moveToGroup(id: t3, groupID: nil) // "Drop here to take it out of the group"
        #expect(store.visibleItems(groupID: nil).map(\.id) == [t3])

        store.toggleGroupHidden(id: g1)
        #expect(store.group(id: g1)?.isHidden == true)
        store.renameGroup(id: g2, to: "Kos")
        #expect(store.group(id: g2)?.name == "Kos")

        store.moveGroup(id: g2, to: 0)
        #expect(store.groups.map(\.id) == [g2, g1])

        store.removeGroup(id: g2)
        #expect(store.groups.map(\.id) == [g1])
        #expect(store.item(id: t2)?.groupID == nil) // task kept

        let reloaded = TodoStore(userDefaults: d)
        #expect(reloaded.groups.map(\.name) == ["Kuliah"])
        #expect(reloaded.group(id: g1)?.isHidden == true)
        #expect(reloaded.item(id: t2) != nil)
    }

    @Test("Undo restores delete, completion, clear-done and group removal in LIFO order")
    func undo() {
        let store = TodoStore(userDefaults: freshDefaults())
        let g = store.createGroup(name: "G")!
        let a = store.add(title: "A", groupID: g)!
        let b = store.add(title: "B")!

        store.toggle(id: a)
        #expect(store.item(id: a)?.isDone == true)
        #expect(store.item(id: a)?.completedAt != nil)
        store.remove(id: b)
        #expect(store.item(id: b) == nil)
        #expect(store.lastUndo?.kind == .deleted)

        store.undo()
        #expect(store.item(id: b) != nil)
        #expect(store.items.first?.id == b) // original position
        store.undo()
        #expect(store.item(id: a)?.isDone == false)

        store.toggle(id: a)
        store.clearCompleted()
        #expect(store.item(id: a) == nil)
        store.undo()
        #expect(store.item(id: a)?.isDone == true)

        store.removeGroup(id: g)
        #expect(store.item(id: a)?.groupID == nil)
        store.undo()
        #expect(store.group(id: g) != nil)
        #expect(store.item(id: a)?.groupID == g)
        store.undo() // the earlier completion
        #expect(!store.canUndo)
    }

    @Test("Filter + group filter + counters persist")
    func filters() {
        let d = freshDefaults()
        let store = TodoStore(userDefaults: d)
        let g = store.createGroup(name: "G")!
        let a = store.add(title: "A")!
        _ = store.add(title: "B", groupID: g)
        store.toggle(id: a)
        #expect(store.incompleteCount == 1)
        let p1 = store.progress(groupID: nil), p2 = store.progress(groupID: g), p3 = store.progress(groupID: nil, all: true)
        #expect(p1.done == 1 && p1.total == 1)
        #expect(p2.done == 0 && p2.total == 1)
        #expect(p3.done == 1 && p3.total == 2)

        store.filter = .active
        #expect(store.visibleItems(groupID: nil).isEmpty)
        store.filter = .done
        #expect(store.visibleItems(groupID: nil).map(\.id) == [a])
        store.groupFilter = g
        #expect(store.visibleGroups.map(\.id) == [g])
        #expect(!store.showsUngrouped)

        let reloaded = TodoStore(userDefaults: d)
        #expect(reloaded.filter == .done)
        #expect(reloaded.groupFilter == g)
    }

    @Test("Details, due date, nudge, attachments, working-on and goal suggestions")
    func details() {
        let store = TodoStore(userDefaults: freshDefaults())
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        let a = store.add(title: "Essay", notes: " outline ", dueDate: due)!
        _ = store.add(title: "essay")
        let c = store.add(title: "Read")!

        #expect(store.item(id: a)?.notes == "outline")
        store.setNotes(id: a, "outline + refs")
        store.rename(id: a, to: "Essay draft")
        store.nudgeDue(id: a, minutes: 15)
        #expect(store.item(id: a)?.dueDate == due.addingTimeInterval(900))
        store.setDue(id: c, date: nil)
        #expect(store.item(id: c)?.dueDate == nil)

        store.attach(path: "/tmp/a.pdf", to: a)
        store.attach(path: "/tmp/a.pdf", to: a) // de-duplicated
        #expect(store.item(id: a)?.attachments.map(\.name) == ["a.pdf"])
        store.removeAttachment(store.item(id: a)!.attachments[0].id, from: a)
        #expect(store.item(id: a)?.attachments.isEmpty == true)

        store.startWorking(on: c)
        #expect(store.workingOnID == c)
        #expect(store.goalSuggestions.first == "Read")
        #expect(store.goalSuggestions.count == 3) // "Essay draft", "essay", "Read" — unique by lowercase
        store.toggle(id: c)
        #expect(store.workingOnID == nil)
    }

    @Test("Auto LMS group imports each assignment once, even after deletion")
    func autoImport() {
        let store = TodoStore(userDefaults: freshDefaults())
        let now = Date()
        let a1 = TodoStore.AutoAssignment(sourceID: "x1", title: "Tugas 1", course: "PBO", dueDate: now.addingTimeInterval(3600))
        let a2 = TodoStore.AutoAssignment(sourceID: "x2", title: "Tugas 2", course: "SDA", dueDate: now.addingTimeInterval(7200))
        #expect(store.importAutoAssignments([a1, a2], groupName: "SCELE") == 2)
        #expect(store.groups.count == 1)
        #expect(store.groups[0].isAuto)
        let imported = store.items.first { $0.sourceID == "x1" }!
        store.remove(id: imported.id)
        #expect(store.importAutoAssignments([a1, a2], groupName: "SCELE") == 0)
        #expect(store.groups.count == 1)
    }
}

@Suite("NotesStore")
@MainActor
struct NotesStoreTests {
    @Test("Legacy single note migrates to the multi-note store")
    func migration() {
        let d = freshDefaults()
        d.set("Old quick note\nline 2", forKey: NotesStore.storageKey)
        let store = NotesStore(userDefaults: d)
        #expect(store.notes.count == 1)
        #expect(store.notes[0].title == "Old quick note")
        #expect(store.notes[0].preview == "line 2")
        #expect(NotesStore(userDefaults: d).notes.count == 1) // migrated only once
    }

    @Test("Create, edit, pin ordering, search, delete + undo")
    func crud() {
        let d = freshDefaults()
        let store = NotesStore(userDefaults: d)
        let t0 = Date(timeIntervalSince1970: 1000)
        let a = store.createNote(body: "Alpha", now: t0)
        let b = store.createNote(body: "Beta", now: t0.addingTimeInterval(10))
        #expect(store.selectedNoteID == b)
        #expect(store.filteredNotes.map(\.id) == [b, a])

        store.updateBody(id: a, "Alpha edited", now: t0.addingTimeInterval(20))
        #expect(store.filteredNotes.map(\.id) == [a, b])
        store.togglePin(id: b)
        #expect(store.filteredNotes.map(\.id) == [b, a])

        store.searchQuery = "edited"
        #expect(store.filteredNotes.map(\.id) == [a])
        store.searchQuery = ""

        store.deleteNote(id: b)
        #expect(store.note(id: b) == nil)
        #expect(store.selectedNoteID == nil)
        store.undoDelete()
        #expect(store.note(id: b)?.isPinned == true)
        #expect(store.selectedNoteID == b)

        let reloaded = NotesStore(userDefaults: d)
        #expect(reloaded.notes.count == 2)
        #expect(reloaded.note(id: a)?.body == "Alpha edited")
        #expect(reloaded.selectedNoteID == b)
        #expect(Note(body: "").displayTitle(language: .en) == "Untitled note")
    }

    @Test("Labels: add, assign, filter, rename, recolor, delete keeps notes")
    func labels() {
        let d = freshDefaults()
        let store = NotesStore(userDefaults: d)
        let l = store.addLabel(name: "Riset", colorHex: "#60a5fa")!
        #expect(store.addLabel(name: "riset", colorHex: "#fff") == nil) // duplicate name
        let a = store.createNote(body: "A")
        let b = store.createNote(body: "B")
        store.setLabel(noteID: a, labelID: l)
        store.labelFilter = l
        #expect(store.filteredNotes.map(\.id) == [a])
        #expect(store.count(labelID: l) == 1)
        let c = store.createNote(body: "C") // new notes inherit the active label filter
        #expect(store.note(id: c)?.labelID == l)
        store.searchQuery = "riset" // search matches label name
        #expect(Set(store.filteredNotes.map(\.id)) == [a, c])
        store.searchQuery = ""

        store.renameLabel(id: l, to: "Research")
        store.recolorLabel(id: l, colorHex: "#f87171")
        #expect(store.label(id: l)?.name == "Research")
        #expect(NotesStore(userDefaults: d).labelFilter == l)

        store.deleteLabel(id: l)
        #expect(store.note(id: a)?.labelID == nil)
        #expect(store.labelFilter == nil)
        #expect(store.notes.count == 3)
        _ = b
    }

    @Test("Floating state and frame persist; tab and panel share one source of truth")
    func floating() {
        let d = freshDefaults()
        let store = NotesStore(userDefaults: d)
        let a = store.createNote(body: "Float me")
        store.setFloating(id: a, true)
        store.setKeepOnTop(id: a, false)
        store.updateFloatingFrame(id: a, FloatingNoteFrame(x: 10, y: 20, width: 50, height: 50))
        #expect(store.floatingNotes.map(\.id) == [a])
        #expect(store.note(id: a)?.floatingFrame == FloatingNoteFrame(x: 10, y: 20, width: 200, height: 140)) // clamped

        // "Panel" edit is visible to the "tab" immediately (same store).
        store.updateBody(id: a, "Edited in panel")
        #expect(store.selectedNote?.body == "Edited in panel")

        let reloaded = NotesStore(userDefaults: d)
        #expect(reloaded.floatingNotes.map(\.id) == [a])
        #expect(reloaded.note(id: a)?.keepOnTop == false)

        store.deleteNote(id: a) // deleting closes the floating window
        #expect(store.floatingNotes.isEmpty)
        store.undoDelete()
        #expect(store.note(id: a)?.isFloating == false)
    }
}
