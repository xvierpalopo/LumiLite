import AppKit
import Foundation
import Observation

// MARK: - File Shelf Item & Store (Zero physical copy, no item cap, no auto-clear, no copy button)

public struct ShelfItem: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let path: String
    public let name: String
    public let size: Int64
    public let isDirectory: Bool
    public let addedAt: Date

    public init(
        id: String? = nil,
        path: String,
        name: String,
        size: Int64,
        isDirectory: Bool,
        addedAt: Date = Date()
    ) {
        self.id = id ?? "\(path)#\(Int(addedAt.timeIntervalSince1970 * 1000))"
        self.path = path
        self.name = name
        self.size = max(0, size)
        self.isDirectory = isDirectory
        self.addedAt = addedAt
    }

    public var url: URL {
        URL(fileURLWithPath: path)
    }

    public var displayName: String {
        if name.lowercased().hasSuffix(".lnk") {
            return String(name.dropLast(4))
        }
        return name
    }

    public var isImage: Bool {
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "bmp", "avif", "heic", "tiff"].contains(ext)
    }

    public var formattedMeta: String {
        if isDirectory { return "Folder" }
        return Self.formatBytes(size)
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }
}

@MainActor
@Observable
public final class FileShelfStore {
    public nonisolated static let storageKey = "di.shelf"

    public private(set) var items: [ShelfItem] = []

    private let userDefaults: UserDefaults
    private let key: String

    public init(userDefaults: UserDefaults = .standard, key: String = FileShelfStore.storageKey) {
        self.userDefaults = userDefaults
        self.key = key
        load()
    }

    /// Adds file URL references persistently without copying physical files.
    /// Deduplicates by standardized path. No item limit and no auto-clear per spec.
    @discardableResult
    public func add(urls: [URL]) -> [ShelfItem] {
        var added: [ShelfItem] = []
        let existingPaths = Set(items.map(\.path))
        var seen = existingPaths

        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            let path = url.path
            guard !path.isEmpty, !seen.contains(path) else { continue }
            seen.insert(path)

            let values = try? url.resourceValues(forKeys: [.localizedNameKey, .fileSizeKey, .isDirectoryKey])
            let name = values?.localizedName ?? url.lastPathComponent
            let isDir = values?.isDirectory ?? false
            let size = Int64(values?.fileSize ?? 0)

            let item = ShelfItem(
                path: path,
                name: name.isEmpty ? url.lastPathComponent : name,
                size: size,
                isDirectory: isDir
            )
            items.append(item)
            added.append(item)
        }

        if !added.isEmpty {
            persist()
        }
        return added
    }

    public func remove(id: String) {
        items.removeAll { $0.id == id }
        persist()
    }

    public func clear() {
        guard !items.isEmpty else { return }
        items.removeAll()
        persist()
    }

    public func open(item: ShelfItem) {
        NSWorkspace.shared.open(item.url)
    }

    private func load() {
        guard let data = userDefaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            userDefaults.set(data, forKey: key)
        }
    }
}

// MARK: - Pinned Apps Store (di.apps)

@MainActor
@Observable
public final class PinnedAppsStore {
    public nonisolated static let storageKey = "di.apps"

    public private(set) var items: [ShelfItem] = []

    private let userDefaults: UserDefaults
    private let key: String

    public init(userDefaults: UserDefaults = .standard, key: String = PinnedAppsStore.storageKey) {
        self.userDefaults = userDefaults
        self.key = key
        if let data = userDefaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data) {
            self.items = decoded
        } else {
            self.items = Self.defaultMacApps()
            persist()
        }
    }

    public func add(urls: [URL]) {
        var existing = Set(items.map(\.path))
        var changed = false
        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            let path = url.path
            guard !path.isEmpty, !existing.contains(path) else { continue }
            existing.insert(path)
            let name = url.deletingPathExtension().lastPathComponent
            items.append(ShelfItem(path: path, name: name, size: 0, isDirectory: true))
            changed = true
        }
        if changed { persist() }
    }

    public func remove(id: String) {
        items.removeAll { $0.id == id }
        persist()
    }

    public func clear() {
        items.removeAll()
        persist()
    }

    public func launch(item: ShelfItem) {
        NSWorkspace.shared.open(item.url)
    }

    private static func defaultMacApps() -> [ShelfItem] {
        let candidates = [
            "/System/Applications/Notes.app",
            "/System/Applications/Calculator.app",
            "/System/Applications/Utilities/Activity Monitor.app"
        ]
        return candidates.compactMap { path in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            let url = URL(fileURLWithPath: path)
            return ShelfItem(
                id: path,
                path: path,
                name: url.deletingPathExtension().lastPathComponent,
                size: 0,
                isDirectory: true
            )
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            userDefaults.set(data, forKey: key)
        }
    }
}
