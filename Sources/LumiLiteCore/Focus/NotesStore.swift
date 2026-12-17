import Foundation
import Observation

// MARK: - Models

public struct NoteLabel: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var colorHex: String

    public init(id: UUID = UUID(), name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }

    /// Accent swatches shared with Settings › Appearance.
    public static let swatches = ["#4ade80", "#60a5fa", "#c084fc", "#f472b6", "#fb923c", "#facc15", "#f87171", "#2dd4bf"]

    public static let defaults: [NoteLabel] = [
        NoteLabel(name: "Kuliah", colorHex: "#60a5fa"),
        NoteLabel(name: "Personal", colorHex: "#f472b6"),
        NoteLabel(name: "Ideas", colorHex: "#facc15"),
    ]
}

public struct FloatingNoteFrame: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let minWidth: Double = 200
    public static let minHeight: Double = 140
    public static let defaultSize = (width: 260.0, height: 220.0)

    public var clamped: FloatingNoteFrame {
        FloatingNoteFrame(x: x, y: y, width: max(width, Self.minWidth), height: max(height, Self.minHeight))
    }
}

public struct Note: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var body: String
    public var labelID: UUID?
    public var isPinned: Bool
    public var createdAt: Date
    public var updatedAt: Date
    /// "Pop out: float this note on your desktop".
    public var isFloating: Bool
    /// "Keep on top" for the floating window.
    public var keepOnTop: Bool
    public var floatingFrame: FloatingNoteFrame?

    public init(
        id: UUID = UUID(),
        body: String = "",
        labelID: UUID? = nil,
        isPinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        isFloating: Bool = false,
        keepOnTop: Bool = true,
        floatingFrame: FloatingNoteFrame? = nil
    ) {
        self.id = id
        self.body = body
        self.labelID = labelID
        self.isPinned = isPinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.isFloating = isFloating
        self.keepOnTop = keepOnTop
        self.floatingFrame = floatingFrame
    }

    /// First non-empty line, or `nil` for "Untitled note".
    public var title: String? {
        body.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
            .map { String($0.prefix(60)) }
    }

    public func displayTitle(language: AppLanguage) -> String {
        title ?? (language == .id ? "Catatan tanpa judul" : "Untitled note")
    }

    /// Body without the title line, for the list preview.
    public var preview: String {
        let lines = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.dropFirst().joined(separator: " ").prefix(90).description
    }
}

// MARK: - Store

/// Multiple notes, labels, pinning and floating desktop state. The notch tab and every
/// floating panel bind to this one store, so edits are mirrored both ways immediately.
@MainActor
@Observable
public final class NotesStore {
    public nonisolated static let storageKey = "di.notes"
    public nonisolated static let notesKey = "di.notes.v2"

    public private(set) var notes: [Note] = []
    public private(set) var labels: [NoteLabel] = []
    public var selectedNoteID: UUID?
    public var searchQuery: String = ""
    public var labelFilter: UUID? {
        didSet { if labelFilter != oldValue { userDefaults.set(labelFilter?.uuidString, forKey: notesKey + ".labelFilter") } }
    }
    /// Last deleted note, kept for "Undo".
    public private(set) var recentlyDeleted: (note: Note, index: Int)?

    private let userDefaults: UserDefaults
    private let legacyKey: String
    private let notesKey: String

    public init(
        userDefaults: UserDefaults = .standard,
        key: String = NotesStore.storageKey,
        notesKey: String = NotesStore.notesKey
    ) {
        self.userDefaults = userDefaults
        self.legacyKey = key
        self.notesKey = notesKey

        if let data = userDefaults.data(forKey: notesKey),
           let decoded = try? JSONDecoder().decode([Note].self, from: data) {
            notes = decoded
        } else if let legacy = userDefaults.string(forKey: key),
                  !legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // One-time migration of the single "Quick Notes" text.
            notes = [Note(body: legacy)]
            persistNotes()
        }

        if let data = userDefaults.data(forKey: notesKey + ".labels"),
           let decoded = try? JSONDecoder().decode([NoteLabel].self, from: data) {
            labels = decoded
        } else {
            labels = NoteLabel.defaults
        }
        if let raw = userDefaults.string(forKey: notesKey + ".labelFilter"), let id = UUID(uuidString: raw),
           labels.contains(where: { $0.id == id }) {
            labelFilter = id
        }
        if let raw = userDefaults.string(forKey: notesKey + ".selected"), let id = UUID(uuidString: raw),
           notes.contains(where: { $0.id == id }) {
            selectedNoteID = id
        }
    }

    // MARK: Derived

    /// Pinned first, then most recently edited; filtered by label and search text.
    public var filteredNotes: [Note] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return notes
            .filter { labelFilter == nil || $0.labelID == labelFilter }
            .filter { note in
                guard !q.isEmpty else { return true }
                if note.body.lowercased().contains(q) { return true }
                if let label = note.labelID.flatMap(label(id:)), label.name.lowercased().contains(q) { return true }
                return false
            }
            .sorted { a, b in
                if a.isPinned != b.isPinned { return a.isPinned }
                return a.updatedAt > b.updatedAt
            }
    }

    public var floatingNotes: [Note] { notes.filter(\.isFloating) }

    public var selectedNote: Note? { selectedNoteID.flatMap(note(id:)) }

    public func note(id: UUID) -> Note? { notes.first { $0.id == id } }
    public func label(id: UUID) -> NoteLabel? { labels.first { $0.id == id } }

    public func count(labelID: UUID?) -> Int {
        guard let labelID else { return notes.count }
        return notes.filter { $0.labelID == labelID }.count
    }

    // MARK: Notes

    @discardableResult
    public func createNote(body: String = "", labelID: UUID? = nil, now: Date = Date()) -> UUID {
        let note = Note(body: body, labelID: labelID ?? labelFilter, createdAt: now)
        notes.insert(note, at: 0)
        select(note.id)
        persistNotes()
        return note.id
    }

    public func select(_ id: UUID?) {
        selectedNoteID = id
        userDefaults.set(id?.uuidString, forKey: notesKey + ".selected")
    }

    /// Autosave on every keystroke; no-op when unchanged so mirrored editors don't loop.
    public func updateBody(id: UUID, _ body: String, now: Date = Date()) {
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].body != body else { return }
        notes[idx].body = body
        notes[idx].updatedAt = now
        persistNotes()
    }

    public func togglePin(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[idx].isPinned.toggle()
        persistNotes()
    }

    public func setLabel(noteID: UUID, labelID: UUID?) {
        guard let idx = notes.firstIndex(where: { $0.id == noteID }) else { return }
        notes[idx].labelID = labelID.flatMap { id in labels.contains { $0.id == id } ? id : nil }
        persistNotes()
    }

    /// "Delete the note": removable with `undoDelete()` until the next delete.
    public func deleteNote(id: UUID) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        var removed = notes.remove(at: idx)
        removed.isFloating = false
        recentlyDeleted = (removed, idx)
        if selectedNoteID == id { select(nil) }
        persistNotes()
    }

    @discardableResult
    public func undoDelete() -> UUID? {
        guard let (note, index) = recentlyDeleted else { return nil }
        notes.insert(note, at: min(index, notes.count))
        recentlyDeleted = nil
        select(note.id)
        persistNotes()
        return note.id
    }

    public func clearUndo() { recentlyDeleted = nil }

    // MARK: Floating

    public func setFloating(id: UUID, _ floating: Bool) {
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].isFloating != floating else { return }
        notes[idx].isFloating = floating
        persistNotes()
    }

    public func setKeepOnTop(id: UUID, _ keepOnTop: Bool) {
        guard let idx = notes.firstIndex(where: { $0.id == id }), notes[idx].keepOnTop != keepOnTop else { return }
        notes[idx].keepOnTop = keepOnTop
        persistNotes()
    }

    public func updateFloatingFrame(id: UUID, _ frame: FloatingNoteFrame) {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return }
        let clamped = frame.clamped
        guard notes[idx].floatingFrame != clamped else { return }
        notes[idx].floatingFrame = clamped
        persistNotes()
    }

    // MARK: Labels

    @discardableResult
    public func addLabel(name: String, colorHex: String) -> UUID? {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              !labels.contains(where: { $0.name.caseInsensitiveCompare(cleaned) == .orderedSame }) else { return nil }
        let label = NoteLabel(name: String(cleaned.prefix(24)), colorHex: colorHex)
        labels.append(label)
        persistLabels()
        return label.id
    }

    public func renameLabel(id: UUID, to name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let idx = labels.firstIndex(where: { $0.id == id }) else { return }
        labels[idx].name = String(cleaned.prefix(24))
        persistLabels()
    }

    public func recolorLabel(id: UUID, colorHex: String) {
        guard let idx = labels.firstIndex(where: { $0.id == id }) else { return }
        labels[idx].colorHex = colorHex
        persistLabels()
    }

    /// Deleting a label keeps its notes, just unlabelled.
    public func deleteLabel(id: UUID) {
        labels.removeAll { $0.id == id }
        for i in notes.indices where notes[i].labelID == id {
            notes[i].labelID = nil
        }
        if labelFilter == id { labelFilter = nil }
        persistLabels()
        persistNotes()
    }

    // MARK: Persistence

    private func persistNotes() {
        if let data = try? JSONEncoder().encode(notes) {
            userDefaults.set(data, forKey: notesKey)
        }
    }

    private func persistLabels() {
        if let data = try? JSONEncoder().encode(labels) {
            userDefaults.set(data, forKey: notesKey + ".labels")
        }
    }
}
