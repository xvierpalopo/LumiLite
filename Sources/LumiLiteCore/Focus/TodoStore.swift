import Foundation
import Observation

// MARK: - Models

public struct TodoAttachment: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var path: String
    public var name: String

    public init(id: UUID = UUID(), path: String, name: String? = nil) {
        self.id = id
        self.path = path
        self.name = name ?? URL(fileURLWithPath: path).lastPathComponent
    }

    public var url: URL { URL(fileURLWithPath: path) }
}

public struct TodoItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var isDone: Bool
    public var createdAt: Date
    /// "Description (optional)".
    public var notes: String
    public var dueDate: Date?
    public var dueHasTime: Bool
    public var groupID: UUID?
    public var attachments: [TodoAttachment]
    public var completedAt: Date?
    /// Stable id of the LMS assignment that created this task (auto SCELE group).
    public var sourceID: String?

    public init(
        id: UUID = UUID(),
        title: String,
        isDone: Bool = false,
        createdAt: Date = Date(),
        notes: String = "",
        dueDate: Date? = nil,
        dueHasTime: Bool = true,
        groupID: UUID? = nil,
        attachments: [TodoAttachment] = [],
        completedAt: Date? = nil,
        sourceID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.isDone = isDone
        self.createdAt = createdAt
        self.notes = notes
        self.dueDate = dueDate
        self.dueHasTime = dueHasTime
        self.groupID = groupID
        self.attachments = attachments
        self.completedAt = completedAt
        self.sourceID = sourceID
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, isDone, createdAt, notes, dueDate, dueHasTime, groupID, attachments, completedAt, sourceID
    }

    /// Decodes the v1 shape (`id,title,isDone,createdAt`) as well as the grouped v2 shape.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        isDone = try c.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
        dueHasTime = try c.decodeIfPresent(Bool.self, forKey: .dueHasTime) ?? true
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        attachments = try c.decodeIfPresent([TodoAttachment].self, forKey: .attachments) ?? []
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID)
    }

    public func isOverdue(now: Date) -> Bool {
        guard !isDone, let dueDate else { return false }
        return dueDate < now
    }
}

public struct TodoGroup: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    /// Show/Hide group (collapsed).
    public var isHidden: Bool
    /// Created by "Add assignments to To-Do" (SCELE group).
    public var isAuto: Bool

    public init(id: UUID = UUID(), name: String, isHidden: Bool = false, isAuto: Bool = false) {
        self.id = id
        self.name = name
        self.isHidden = isHidden
        self.isAuto = isAuto
    }
}

public enum TodoFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case all
    case active
    case done

    public var id: String { rawValue }

    public func title(language: AppLanguage) -> String {
        let isID = language == .id
        switch self {
        case .all: return isID ? "Semua" : "All"
        case .active: return isID ? "Aktif" : "Active"
        case .done: return isID ? "Selesai" : "Done"
        }
    }

    public func includes(_ item: TodoItem) -> Bool {
        switch self {
        case .all: return true
        case .active: return !item.isDone
        case .done: return item.isDone
        }
    }
}

public enum TodoUndoKind: String, Sendable {
    case deleted
    case completed
    case reopened
    case clearedDone
    case groupRemoved
    case moved
}

public struct TodoUndoEntry: Sendable {
    public let kind: TodoUndoKind
    public let subject: String
    fileprivate let items: [TodoItem]
    fileprivate let groups: [TodoGroup]
    fileprivate let workingOnID: UUID?

    public func message(language: AppLanguage) -> String {
        let isID = language == .id
        switch kind {
        case .deleted: return isID ? "“\(subject)” dihapus" : "Deleted “\(subject)”"
        case .completed: return isID ? "“\(subject)” selesai" : "Done: “\(subject)”"
        case .reopened: return isID ? "“\(subject)” dibuka lagi" : "Reopened “\(subject)”"
        case .clearedDone: return isID ? "Tugas selesai dibersihkan" : "Cleared done tasks"
        case .groupRemoved: return isID ? "Grup “\(subject)” dihapus" : "Removed group “\(subject)”"
        case .moved: return isID ? "“\(subject)” dipindah" : "Moved “\(subject)”"
        }
    }
}

// MARK: - Store

@MainActor
@Observable
public final class TodoStore {
    public nonisolated static let storageKey = "di.todo"
    public nonisolated static let maxUndoDepth = 30
    public nonisolated static let maxGoalLength = 80

    public private(set) var items: [TodoItem] = []
    public private(set) var groups: [TodoGroup] = []
    public var filter: TodoFilter = .all {
        didSet { if filter != oldValue { userDefaults.set(filter.rawValue, forKey: key + ".filter") } }
    }
    /// `nil` = every group; otherwise only that group ("ungrouped" uses `ungroupedFilterID`).
    public var groupFilter: UUID? {
        didSet { if groupFilter != oldValue { userDefaults.set(groupFilter?.uuidString, forKey: key + ".groupFilter") } }
    }
    public private(set) var workingOnID: UUID?
    public private(set) var undoStack: [TodoUndoEntry] = []
    /// Fired when a task is completed or deleted so an active countdown bound to that task can stop.
    public var onTaskFinishedOrDeleted: ((UUID) -> Void)?

    public nonisolated static let ungroupedFilterID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    private var importedSourceIDs: Set<String> = []
    private let userDefaults: UserDefaults
    private let key: String

    public init(userDefaults: UserDefaults = .standard, key: String = TodoStore.storageKey) {
        self.userDefaults = userDefaults
        self.key = key
        if let data = userDefaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([TodoItem].self, from: data) {
            items = decoded
        }
        if let data = userDefaults.data(forKey: key + ".groups"),
           let decoded = try? JSONDecoder().decode([TodoGroup].self, from: data) {
            groups = decoded
        }
        if let raw = userDefaults.string(forKey: key + ".filter"), let f = TodoFilter(rawValue: raw) {
            filter = f
        }
        if let raw = userDefaults.string(forKey: key + ".groupFilter"), let id = UUID(uuidString: raw) {
            groupFilter = id
        }
        if let raw = userDefaults.string(forKey: key + ".working"), let id = UUID(uuidString: raw),
           items.contains(where: { $0.id == id && !$0.isDone }) {
            workingOnID = id
        }
        importedSourceIDs = Set(userDefaults.stringArray(forKey: key + ".imported") ?? [])
        // Drop dangling group references (e.g. data from an older build).
        let groupIDs = Set(groups.map(\.id))
        for i in items.indices where items[i].groupID.map({ !groupIDs.contains($0) }) ?? false {
            items[i].groupID = nil
        }
    }

    // MARK: Derived

    public var incompleteCount: Int { items.filter { !$0.isDone }.count }
    public var doneCount: Int { items.filter(\.isDone).count }

    /// "{done} of {total} done" for a group (`nil` = ungrouped) or, with `all`, every task.
    public func progress(groupID: UUID?, all: Bool = false) -> (done: Int, total: Int) {
        let scoped = all ? items : items.filter { $0.groupID == groupID }
        return (scoped.filter(\.isDone).count, scoped.count)
    }

    /// Items of a group in display order, after the active filter.
    public func visibleItems(groupID: UUID?) -> [TodoItem] {
        items.filter { $0.groupID == groupID && filter.includes($0) }
    }

    /// Groups shown under the current group filter.
    public var visibleGroups: [TodoGroup] {
        guard let groupFilter else { return groups }
        return groups.filter { $0.id == groupFilter }
    }

    public var showsUngrouped: Bool {
        groupFilter == nil || groupFilter == Self.ungroupedFilterID
    }

    public func item(id: UUID) -> TodoItem? { items.first { $0.id == id } }
    public func group(id: UUID) -> TodoGroup? { groups.first { $0.id == id } }

    public var workingOnItem: TodoItem? { workingOnID.flatMap(item(id:)) }

    /// Unique suggestions for "Goal for this timer (optional)": the task being worked on first, then open tasks.
    public var goalSuggestions: [String] {
        var seen = Set<String>()
        var out: [String] = []
        let ordered = (workingOnItem.map { [$0] } ?? []) + items.filter { !$0.isDone }
        for item in ordered {
            let title = String(item.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxGoalLength))
            guard !title.isEmpty, seen.insert(title.lowercased()).inserted else { continue }
            out.append(title)
        }
        return out
    }

    /// Open tasks due on the given day (used by Today/Calendar).
    public func items(dueOn day: Date, calendar: Calendar = .current) -> [TodoItem] {
        items.filter { item in
            guard let due = item.dueDate else { return false }
            return calendar.isDate(due, inSameDayAs: day)
        }
    }

    // MARK: Undo

    public var canUndo: Bool { !undoStack.isEmpty }
    public var lastUndo: TodoUndoEntry? { undoStack.last }

    @discardableResult
    public func undo() -> TodoUndoEntry? {
        guard let entry = undoStack.popLast() else { return nil }
        items = entry.items
        groups = entry.groups
        workingOnID = entry.workingOnID
        persistAll()
        return entry
    }

    public func dismissUndo() {
        undoStack.removeAll()
    }

    private func recordUndo(_ kind: TodoUndoKind, subject: String) {
        undoStack.append(TodoUndoEntry(kind: kind, subject: subject, items: items, groups: groups, workingOnID: workingOnID))
        if undoStack.count > Self.maxUndoDepth {
            undoStack.removeFirst(undoStack.count - Self.maxUndoDepth)
        }
    }

    // MARK: Tasks

    @discardableResult
    public func add(
        title: String,
        notes: String = "",
        dueDate: Date? = nil,
        dueHasTime: Bool = true,
        groupID: UUID? = nil
    ) -> UUID? {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let validGroup = groupID.flatMap { id in groups.contains { $0.id == id } ? id : nil }
        let item = TodoItem(
            title: cleaned,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            dueDate: dueDate,
            dueHasTime: dueHasTime,
            groupID: validGroup
        )
        // New tasks go on top of their own group.
        let insertAt = items.firstIndex { $0.groupID == validGroup } ?? items.count
        items.insert(item, at: validGroup == nil ? 0 : insertAt)
        persistItems()
        return item.id
    }

    public func toggle(id: UUID, now: Date = Date()) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        recordUndo(items[idx].isDone ? .reopened : .completed, subject: items[idx].title)
        items[idx].isDone.toggle()
        let becameDone = items[idx].isDone
        items[idx].completedAt = becameDone ? now : nil
        if becameDone && workingOnID == id { setWorkingOn(nil) }
        persistItems()
        if becameDone {
            onTaskFinishedOrDeleted?(id)
        }
    }

    public func remove(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        recordUndo(.deleted, subject: items[idx].title)
        items.remove(at: idx)
        if workingOnID == id { setWorkingOn(nil) }
        persistItems()
        onTaskFinishedOrDeleted?(id)
    }

    public func clearCompleted() {
        guard items.contains(where: \.isDone) else { return }
        recordUndo(.clearedDone, subject: "")
        items.removeAll { $0.isDone }
        persistItems()
    }

    public func rename(id: UUID, to title: String) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let idx = items.firstIndex(where: { $0.id == id }), items[idx].title != cleaned else { return }
        items[idx].title = cleaned
        persistItems()
    }

    public func setNotes(id: UUID, _ notes: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }), items[idx].notes != notes else { return }
        items[idx].notes = notes
        persistItems()
    }

    public func setDue(id: UUID, date: Date?, hasTime: Bool = true) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].dueDate = date
        items[idx].dueHasTime = date == nil ? true : hasTime
        persistItems()
    }

    /// Clock arrows in the due picker: ±15 minutes.
    public func nudgeDue(id: UUID, minutes: Int) {
        guard let idx = items.firstIndex(where: { $0.id == id }), let due = items[idx].dueDate else { return }
        items[idx].dueDate = due.addingTimeInterval(Double(minutes) * 60)
        items[idx].dueHasTime = true
        persistItems()
    }

    // MARK: Reorder

    /// Moves a task to `index` among the tasks of `groupID` (display order). Index is clamped.
    public func move(id: UUID, toGroup groupID: UUID?, at index: Int) {
        guard let from = items.firstIndex(where: { $0.id == id }) else { return }
        let validGroup = groupID.flatMap { gid in groups.contains { $0.id == gid } ? gid : nil }
        var item = items.remove(at: from)
        let changedGroup = item.groupID != validGroup
        if changedGroup { recordUndoAfterRemoval(item, originalIndex: from) }
        item.groupID = validGroup
        let positions = items.indices.filter { items[$0].groupID == validGroup }
        let clamped = min(max(index, 0), positions.count)
        let insertAt: Int
        if positions.isEmpty {
            insertAt = validGroup == nil ? 0 : items.count
        } else if clamped == positions.count {
            insertAt = positions[positions.count - 1] + 1
        } else {
            insertAt = positions[clamped]
        }
        items.insert(item, at: insertAt)
        persistItems()
    }

    /// "Drag to group" / "Drop here to take it out of the group".
    public func moveToGroup(id: UUID, groupID: UUID?) {
        let count = items.filter { $0.groupID == groupID }.count
        move(id: id, toGroup: groupID, at: groupID == nil ? 0 : count)
    }

    /// Keyboard reorder ("Use the up and down arrow keys"): swaps with the neighbour in the same group.
    public func moveUp(id: UUID) { step(id: id, by: -1) }
    public func moveDown(id: UUID) { step(id: id, by: 1) }

    private func step(id: UUID, by delta: Int) {
        guard let item = item(id: id) else { return }
        let siblings = items.filter { $0.groupID == item.groupID }
        guard let pos = siblings.firstIndex(where: { $0.id == id }) else { return }
        let target = pos + delta
        guard siblings.indices.contains(target) else { return }
        move(id: id, toGroup: item.groupID, at: target)
    }

    private func recordUndoAfterRemoval(_ item: TodoItem, originalIndex: Int) {
        var snapshot = items
        snapshot.insert(item, at: min(originalIndex, snapshot.count))
        undoStack.append(TodoUndoEntry(kind: .moved, subject: item.title, items: snapshot, groups: groups, workingOnID: workingOnID))
        if undoStack.count > Self.maxUndoDepth { undoStack.removeFirst() }
    }

    // MARK: Groups

    @discardableResult
    public func createGroup(name: String, isAuto: Bool = false) -> UUID? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let group = TodoGroup(name: String(cleaned.prefix(40)), isAuto: isAuto)
        groups.append(group)
        persistGroups()
        return group.id
    }

    public func renameGroup(id: UUID, to name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let idx = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[idx].name = String(cleaned.prefix(40))
        persistGroups()
    }

    /// Show/Hide group.
    public func toggleGroupHidden(id: UUID) {
        guard let idx = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[idx].isHidden.toggle()
        persistGroups()
    }

    /// "Remove the group (its tasks are kept)": tasks move to the ungrouped list, in order.
    public func removeGroup(id: UUID) {
        guard let idx = groups.firstIndex(where: { $0.id == id }) else { return }
        recordUndo(.groupRemoved, subject: groups[idx].name)
        groups.remove(at: idx)
        for i in items.indices where items[i].groupID == id {
            items[i].groupID = nil
        }
        if groupFilter == id { groupFilter = nil }
        persistAll()
    }

    public func moveGroup(id: UUID, to index: Int) {
        guard let from = groups.firstIndex(where: { $0.id == id }) else { return }
        let group = groups.remove(at: from)
        groups.insert(group, at: min(max(index, 0), groups.count))
        persistGroups()
    }

    // MARK: Working on / focus

    /// "Start working on {title}": marks the task as the current focus.
    public func startWorking(on id: UUID) {
        guard items.contains(where: { $0.id == id && !$0.isDone }) else { return }
        setWorkingOn(id)
    }

    public func stopWorking() { setWorkingOn(nil) }

    private func setWorkingOn(_ id: UUID?) {
        workingOnID = id
        userDefaults.set(id?.uuidString, forKey: key + ".working")
    }

    // MARK: Attachments ("Release to attach to this task")

    public func attach(path: String, to id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }),
              !items[idx].attachments.contains(where: { $0.path == path }) else { return }
        items[idx].attachments.append(TodoAttachment(path: path))
        persistItems()
    }

    public func removeAttachment(_ attachmentID: UUID, from id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].attachments.removeAll { $0.id == attachmentID }
        persistItems()
    }

    // MARK: Auto group from LMS ("Add assignments to To-Do")

    public struct AutoAssignment: Equatable, Sendable {
        public let sourceID: String
        public let title: String
        public let course: String
        public let dueDate: Date

        public init(sourceID: String, title: String, course: String, dueDate: Date) {
            self.sourceID = sourceID
            self.title = title
            self.course = course
            self.dueDate = dueDate
        }
    }

    /// Each new assignment lands once in the auto group named `groupName` (created on demand).
    /// A task the user deleted is never re-added, because its source id stays imported.
    @discardableResult
    public func importAutoAssignments(_ assignments: [AutoAssignment], groupName: String) -> Int {
        let fresh = assignments.filter { !importedSourceIDs.contains($0.sourceID) }
        guard !fresh.isEmpty else { return 0 }
        let groupID: UUID
        if let existing = groups.first(where: { $0.isAuto && $0.name == groupName }) {
            groupID = existing.id
        } else {
            let group = TodoGroup(name: groupName, isAuto: true)
            groups.append(group)
            groupID = group.id
        }
        for a in fresh.sorted(by: { $0.dueDate < $1.dueDate }) {
            items.append(TodoItem(
                title: a.title,
                notes: a.course,
                dueDate: a.dueDate,
                dueHasTime: true,
                groupID: groupID,
                sourceID: a.sourceID
            ))
            importedSourceIDs.insert(a.sourceID)
        }
        userDefaults.set(Array(importedSourceIDs).sorted(), forKey: key + ".imported")
        persistAll()
        return fresh.count
    }

    // MARK: Persistence

    private func persistAll() {
        persistItems()
        persistGroups()
    }

    private func persistItems() {
        if let data = try? JSONEncoder().encode(items) {
            userDefaults.set(data, forKey: key)
        }
    }

    private func persistGroups() {
        if let data = try? JSONEncoder().encode(groups) {
            userDefaults.set(data, forKey: key + ".groups")
        }
    }
}
