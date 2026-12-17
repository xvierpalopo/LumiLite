import AppKit
import ImageIO
import LumiLiteCore
import QuickLookThumbnailing
import SwiftUI

// MARK: - Thumbnail Cache (Native QLThumbnailGenerator + NSImage + NSWorkspace)

@MainActor
public final class ShelfThumbnailCache {
    public static let shared = ShelfThumbnailCache()
    public static let maxEntries = 64
    public static let maxTotalBytes = 16 * 1024 * 1024

    private let cache = NSCache<NSString, NSImage>()
    private var lruOrder: [String] = []
    private var itemBytes: [String: Int] = [:]
    private var totalBytes = 0
    private var inFlightPaths: Set<String> = []

    public init() {
        cache.countLimit = Self.maxEntries
        cache.totalCostLimit = Self.maxTotalBytes
    }

    public func cachedImage(for path: String) -> NSImage? {
        if let img = cache.object(forKey: path as NSString) {
            touch(path)
            return img
        }
        if let staleBytes = itemBytes.removeValue(forKey: path) {
            totalBytes = max(0, totalBytes - staleBytes)
            lruOrder.removeAll { $0 == path }
        }
        return nil
    }

    public func clear() {
        cache.removeAllObjects()
        lruOrder.removeAll()
        itemBytes.removeAll()
        totalBytes = 0
    }

    private func touch(_ path: String) {
        if let idx = lruOrder.firstIndex(of: path) {
            lruOrder.remove(at: idx)
            lruOrder.append(path)
        }
    }

    private func store(_ image: NSImage, for path: String) {
        let cost = Self.estimatedBytes(for: image)
        if let oldBytes = itemBytes.removeValue(forKey: path) {
            totalBytes = max(0, totalBytes - oldBytes)
            lruOrder.removeAll { $0 == path }
        }
        cache.setObject(image, forKey: path as NSString, cost: cost)
        itemBytes[path] = cost
        totalBytes += cost
        lruOrder.append(path)
        while lruOrder.count > Self.maxEntries
            || (totalBytes > Self.maxTotalBytes && lruOrder.count > 1)
        {
            let evicted = lruOrder.removeFirst()
            cache.removeObject(forKey: evicted as NSString)
            if let bytes = itemBytes.removeValue(forKey: evicted) {
                totalBytes = max(0, totalBytes - bytes)
            }
        }
    }

    private static func estimatedBytes(for image: NSImage) -> Int {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return max(1, rep.pixelsWide * rep.pixelsHigh * 4)
        }
        let width = max(1, Int(image.size.width.rounded()))
        let height = max(1, Int(image.size.height.rounded()))
        return max(1, width * height * 4)
    }

    public func prewarm(items: [ShelfItem], limit: Int = 12) {
        let targets = Array(items.prefix(limit)).filter { item in
            cache.object(forKey: item.path as NSString) == nil && !inFlightPaths.contains(item.path)
        }
        guard !targets.isEmpty else { return }
        Task(priority: .utility) { @MainActor [weak self] in
            guard let self else { return }
            for item in targets {
                _ = await self.loadThumbnail(for: item)
            }
        }
    }

    public func loadThumbnail(for item: ShelfItem) async -> NSImage {
        if let existing = cachedImage(for: item.path) {
            return existing
        }

        inFlightPaths.insert(item.path)
        defer { inFlightPaths.remove(item.path) }

        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let request = QLThumbnailGenerator.Request(
            fileAt: item.url,
            size: CGSize(width: 120, height: 112),
            scale: scale,
            representationTypes: .thumbnail
        )
        if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
            let img = rep.nsImage
            store(img, for: item.path)
            return img
        }

        let url = item.url
        let isImage = item.isImage
        if isImage {
            let maxPixelSize = Int((120.0 * scale).rounded())
            let cgImage: CGImage? = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            if let cgImage {
                let img = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                store(img, for: item.path)
                return img
            }
        }

        let fallback = NSWorkspace.shared.icon(forFile: item.path)
        store(fallback, for: item.path)
        return fallback
    }
}

// MARK: - File Shelf Tab (1:1 with lumi-ui-spec.md §3: NO copy button, NO item limit, NO auto-clear)

public struct FileShelfTabView: View {
    let store: FileShelfStore
    let palette: ThemePalette
    let soundPlayer: SoundEffectPlayer
    let settings: LumiSettings

    private var isID: Bool { settings.language == .id }

    public var body: some View {
        VStack(spacing: 6) {
            // Clear lives in the header chip row (Lumi `chip`, ExpandedNotchView).
            if store.items.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.text3)
                    Text(isID ? "Jatuhkan file dari Finder di sini" : "Drop files from Finder here")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text(isID ? "Klik untuk membuka · Seret keluar > 6 pt ke aplikasi lain" : "Click to open · Drag out > 6 pt to drop into another app")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text2)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(store.items) { item in
                            ShelfTileView(
                                item: item,
                                showMeta: true,
                                allowDragOut: true,
                                isID: isID,
                                palette: palette,
                                onOpen: {
                                    soundPlayer.play(.tap, settings: settings)
                                    store.open(item: item)
                                },
                                onRemove: {
                                    soundPlayer.play(.tap, settings: settings)
                                    store.remove(id: item.id)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Pinned Apps Tab (di.apps)

public struct PinnedAppsTabView: View {
    let store: PinnedAppsStore
    let palette: ThemePalette
    let soundPlayer: SoundEffectPlayer
    let settings: LumiSettings

    private var isID: Bool { settings.language == .id }

    public var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(isID ? "Aplikasi" : "Apps")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text2)
                Spacer()
                if !store.items.isEmpty {
                    Button(isID ? "Bersihkan" : "Clear") {
                        soundPlayer.play(.tap, settings: settings)
                        store.clear()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.text2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(palette.raised))
                }
            }

            if store.items.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.text3)
                    Text(isID ? "Seret aplikasi ke sini untuk menyematkan" : "Drag apps here to pin")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(store.items) { item in
                            ShelfTileView(
                                item: item,
                                showMeta: false,
                                allowDragOut: false,
                                isID: isID,
                                palette: palette,
                                onOpen: {
                                    soundPlayer.play(.tap, settings: settings)
                                    store.launch(item: item)
                                },
                                onRemove: {
                                    soundPlayer.play(.tap, settings: settings)
                                    store.remove(id: item.id)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Single Tile + Native Drag-Out (NSDraggingSource > 6 pt)

private struct ShelfTileView: View {
    let item: ShelfItem
    let showMeta: Bool
    let allowDragOut: Bool
    let isID: Bool
    let palette: ThemePalette
    let onOpen: () -> Void
    let onRemove: () -> Void

    @State private var thumbnail: NSImage?
    @State private var isHovered = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.raised)
                    if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .scaledToFit()
                            .padding(item.isImage ? 2 : 6)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    } else {
                        Image(systemName: item.isDirectory ? "folder.fill" : (item.isImage ? "photo" : "doc.fill"))
                            .font(.system(size: 22))
                            .foregroundStyle(palette.text2)
                    }
                }
                .frame(width: 60, height: 56)

                Text(item.displayName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if showMeta {
                    Text(item.formattedMeta)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.foreground.opacity(0.55))
                        .lineLimit(1)
                }
            }
            .frame(width: 92)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isHovered ? palette.raised : .clear)
            )
            .overlay {
                ShelfTileDragHost(
                    url: item.url,
                    dragImage: thumbnail,
                    allowDragOut: allowDragOut,
                    excludeRemoveButtonZone: isHovered,
                    onClickOpen: onOpen
                )
            }
            .zIndex(1)

            if isHovered {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.foreground)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(palette.pressed))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(isID ? "Hapus dari rak" : "Remove")
                .offset(x: -4, y: 2)
                .zIndex(10)
                .transition(.opacity)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .task(id: item.path) {
            if let cached = ShelfThumbnailCache.shared.cachedImage(for: item.path) {
                thumbnail = cached
            } else {
                thumbnail = await ShelfThumbnailCache.shared.loadThumbnail(for: item)
            }
        }
    }
}

/// AppKit NSDraggingSource wrapper:
/// - Click (pointer movement <= 6 pt) calls onClickOpen (NSWorkspace.shared.open).
/// - Drag (Euclidean distance > 6 pt) begins native macOS file drag-out session.
private struct ShelfTileDragHost: NSViewRepresentable {
    let url: URL
    let dragImage: NSImage?
    let allowDragOut: Bool
    let excludeRemoveButtonZone: Bool
    let onClickOpen: () -> Void

    func makeNSView(context: Context) -> ShelfTileDragNSView {
        let view = ShelfTileDragNSView()
        view.url = url
        view.dragImage = dragImage
        view.allowDragOut = allowDragOut
        view.excludeRemoveButtonZone = excludeRemoveButtonZone
        view.onClickOpen = onClickOpen
        return view
    }

    func updateNSView(_ nsView: ShelfTileDragNSView, context: Context) {
        nsView.url = url
        nsView.dragImage = dragImage
        nsView.allowDragOut = allowDragOut
        nsView.excludeRemoveButtonZone = excludeRemoveButtonZone
        nsView.onClickOpen = onClickOpen
    }
}

private final class ShelfTileDragNSView: NSView, NSDraggingSource {
    var url: URL?
    var dragImage: NSImage?
    var allowDragOut: Bool = true
    var excludeRemoveButtonZone: Bool = false
    var onClickOpen: (() -> Void)?

    private var mouseDownLocation: NSPoint?
    private var didStartDrag = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if excludeRemoveButtonZone {
            let local = convert(point, from: superview)
            // Leave the top-right × button corner unobstructed for SwiftUI button hit-testing.
            if local.x >= bounds.width - 26 && local.y >= bounds.height - 24 {
                return nil
            }
        }
        return hit
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard allowDragOut, !didStartDrag, let start = mouseDownLocation, let url else { return }
        let current = convert(event.locationInWindow, from: nil)
        let dist = hypot(current.x - start.x, current.y - start.y)
        guard dist > 6.0 else { return }

        didStartDrag = true
        let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
        let img = dragImage ?? NSWorkspace.shared.icon(forFile: url.path)
        let frame = NSRect(x: current.x - 24, y: current.y - 24, width: 48, height: 48)
        draggingItem.setDraggingFrame(frame, contents: img)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownLocation = nil
            didStartDrag = false
        }
        guard !didStartDrag, let start = mouseDownLocation else { return }
        let current = convert(event.locationInWindow, from: nil)
        if hypot(current.x - start.x, current.y - start.y) <= 6.0 {
            onClickOpen?()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .link] : .copy
    }
}
