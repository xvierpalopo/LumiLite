import AppKit
import ImageIO
import LumiLiteCore
import QuickLookThumbnailing
import SwiftUI

// MARK: - Thumbnail Cache (Native QLThumbnailGenerator + NSImage + NSWorkspace)

@MainActor
public final class ShelfThumbnailCache {
    public static let shared = ShelfThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()
    private var inFlightPaths: Set<String> = []

    public func cachedImage(for path: String) -> NSImage? {
        cache.object(forKey: path as NSString)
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
        if let existing = cache.object(forKey: item.path as NSString) {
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
            cache.setObject(img, forKey: item.path as NSString)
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
                cache.setObject(img, forKey: item.path as NSString)
                return img
            }
        }

        let fallback = NSWorkspace.shared.icon(forFile: item.path)
        cache.setObject(fallback, forKey: item.path as NSString)
        return fallback
    }
}

// MARK: - File Shelf Tab (1:1 with lumi-ui-spec.md §3: NO copy button, NO item limit, NO auto-clear)

public struct FileShelfTabView: View {
    let store: FileShelfStore
    let palette: ThemePalette
    let soundPlayer: SoundEffectPlayer
    let settings: LumiSettings

    public var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("File Shelf")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text2)
                if !store.items.isEmpty {
                    Text("(\(store.items.count))")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text3)
                }
                Spacer()
                if !store.items.isEmpty {
                    Button("Clear") {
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
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.text3)
                    Text("Drop files from Finder here")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text("Click to open · Drag out > 6 pt to drop into another app")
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

    public var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Apps")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text2)
                Spacer()
                if !store.items.isEmpty {
                    Button("Clear") {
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
                    Text("Drag apps here to pin")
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
                    onClickOpen: onOpen
                )
            }

            if isHovered {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.foreground)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(palette.pressed))
                }
                .buttonStyle(.plain)
                .offset(x: -4, y: 2)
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
    let onClickOpen: () -> Void

    func makeNSView(context: Context) -> ShelfTileDragNSView {
        let view = ShelfTileDragNSView()
        view.url = url
        view.dragImage = dragImage
        view.allowDragOut = allowDragOut
        view.onClickOpen = onClickOpen
        return view
    }

    func updateNSView(_ nsView: ShelfTileDragNSView, context: Context) {
        nsView.url = url
        nsView.dragImage = dragImage
        nsView.allowDragOut = allowDragOut
        nsView.onClickOpen = onClickOpen
    }
}

private final class ShelfTileDragNSView: NSView, NSDraggingSource {
    var url: URL?
    var dragImage: NSImage?
    var allowDragOut: Bool = true
    var onClickOpen: (() -> Void)?

    private var mouseDownLocation: NSPoint?
    private var didStartDrag = false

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
