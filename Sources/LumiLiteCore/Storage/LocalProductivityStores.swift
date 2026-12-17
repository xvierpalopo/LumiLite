import Foundation
import Observation

// To-do and Notes stores live in `LumiLiteCore/Focus/`.

// MARK: - Local Deadlines Store (Deadlist)

public struct LocalDeadline: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var course: String
    public var dueDate: Date
    public var isDone: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        course: String = "",
        dueDate: Date,
        isDone: Bool = false
    ) {
        self.id = id
        self.title = title
        self.course = course
        self.dueDate = dueDate
        self.isDone = isDone
    }
}

@MainActor
@Observable
public final class DeadlineStore {
    public nonisolated static let storageKey = "di.deadlist"

    public private(set) var items: [LocalDeadline] = []

    private let userDefaults: UserDefaults
    private let key: String

    public init(userDefaults: UserDefaults = .standard, key: String = DeadlineStore.storageKey) {
        self.userDefaults = userDefaults
        self.key = key
        if let data = userDefaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([LocalDeadline].self, from: data) {
            self.items = decoded
        }
    }

    public func add(title: String, course: String = "", dueDate: Date) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        items.append(LocalDeadline(title: cleaned, course: course.trimmingCharacters(in: .whitespacesAndNewlines), dueDate: dueDate))
        items.sort { $0.dueDate < $1.dueDate }
        persist()
    }

    public func toggle(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isDone.toggle()
        persist()
    }

    public func remove(id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    /// Returns the most urgent active deadline within -30 minutes to +3 hours per spec §1.2.
    public func urgentDeadline(now: Date = Date()) -> LocalDeadline? {
        items.first { item in
            guard !item.isDone else { return false }
            let delta = item.dueDate.timeIntervalSince(now)
            return delta >= -30 * 60 && delta <= 3 * 3600
        }
    }

    public func dueTodayCount(now: Date = Date()) -> Int {
        let cal = Calendar.current
        return items.filter { !$0.isDone && cal.isDate($0.dueDate, inSameDayAs: now) }.count
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            userDefaults.set(data, forKey: key)
        }
    }
}
