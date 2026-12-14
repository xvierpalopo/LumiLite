import LumiLiteCore
import SwiftUI

public struct ClipboardTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var hoveredEntryID: UUID?
    @State private var copiedEntryID: UUID?

    public var body: some View {
        let store = viewModel.clipboardStore
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("Clipboard")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text2)
                Text("(\(store.entries.count)/\(ClipboardHistoryStore.maxItems))")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text3)

                Spacer()

                Button(viewModel.settings.clipPaused ? "Resume" : "Pause") {
                    viewModel.settings.clipPaused.toggle()
                    viewModel.soundPlayer.play(.toggle, settings: viewModel.settings)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(viewModel.settings.clipPaused ? ThemePalette.warn : palette.text2)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(palette.raised))

                if !store.entries.isEmpty {
                    Button("Clear") {
                        store.clear()
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.text2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(palette.raised))
                }
            }

            if store.entries.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: viewModel.settings.clipPaused ? "pause.circle" : "doc.on.clipboard")
                        .font(.system(size: 22))
                        .foregroundStyle(palette.text3)
                    Text(viewModel.settings.clipPaused ? "Clipboard history paused" : "Clipboard history is empty")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                    Text(privacySubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.text2)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(store.entries) { entry in
                            let isMasked = viewModel.settings.clipMask && hoveredEntryID != entry.id
                            let isCopied = copiedEntryID == entry.id

                            HStack(spacing: 8) {
                                Text(entry.text)
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.foreground)
                                    .lineLimit(2)
                                    .blur(radius: isMasked ? 6 : 0)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Button {
                                    store.copyEntry(entry)
                                    viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                                    copiedEntryID = entry.id
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                        if copiedEntryID == entry.id { copiedEntryID = nil }
                                    }
                                } label: {
                                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(isCopied ? ThemePalette.charge : palette.foreground)
                                        .frame(width: 24, height: 24)
                                        .background(Circle().fill(palette.pressed))
                                }
                                .buttonStyle(.plain)
                                .help("Copy to clipboard")

                                Button {
                                    store.remove(id: entry.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(palette.text2)
                                        .frame(width: 20, height: 20)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(palette.raised)
                            )
                            .onHover { hovering in
                                hoveredEntryID = hovering ? entry.id : (hoveredEntryID == entry.id ? nil : hoveredEntryID)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var privacySubtitle: String {
        let clearStr = viewModel.settings.clipAutoClear == 0
            ? "Auto-clear off"
            : "Auto-clears after \(viewModel.settings.clipAutoClear)m"
        let secretStr = viewModel.settings.clipSkipSecrets ? "Skipping passwords & tokens" : "All text captured"
        return "\(clearStr) · \(secretStr)"
    }
}
