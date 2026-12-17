import AppKit
import LumiLiteCore
import QuartzCore
import SwiftUI

// MARK: - Prompter (Lumi `MR`)

public struct PrompterTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    public init(viewModel: NotchViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    public var body: some View {
        if FullscreenPageController.shared.presented == .prompter {
            FocusEmptyState(
                title: viewModel.settings.language.isID ? "Prompter sedang layar penuh" : "Prompter is fullscreen",
                subtitle: viewModel.settings.language.isID ? "Tekan Esc di jendela itu untuk kembali." : "Press Esc in that window to come back.",
                systemImage: "arrow.up.left.and.arrow.down.right",
                palette: palette,
                actionTitle: viewModel.settings.language.isID ? "Tutup layar penuh" : "Exit fullscreen",
                action: { FullscreenPageController.shared.dismiss() }
            )
        } else {
            PrompterSurface(viewModel: viewModel, palette: palette, isFullscreen: false)
        }
    }
}

struct PrompterSurface: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette
    let isFullscreen: Bool

    @FocusState private var editorFocused: Bool
    @FocusState private var readerFocused: Bool

    private var prompter: PrompterController { FocusExtras.shared.prompter }
    private var lang: AppLanguage { viewModel.settings.language }
    private var isID: Bool { lang.isID }
    private var isReaderMode: Bool { !(prompter.isEditing || !prompter.hasScript) }

    var body: some View {
        VStack(spacing: 7) {
            if !isReaderMode {
                editor
            } else {
                reader
            }
            controls
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable(isReaderMode)
        .focused($readerFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .onAppear {
            prompter.beginVisible()
            if isReaderMode { readerFocused = true }
        }
        .onDisappear { prompter.endVisible() }
        .onChange(of: isReaderMode) { _, nowReader in
            if nowReader { readerFocused = true }
        }
    }

    // MARK: Editor

    private var editor: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(get: { prompter.script }, set: { prompter.script = $0 }))
                    .font(.system(size: 13))
                    .foregroundStyle(palette.foreground)
                    .scrollContentBackground(.hidden)
                    .focused($editorFocused)
                    .padding(6)
                if prompter.script.isEmpty {
                    Text(isID ? "Tempel atau tulis naskahmu…" : "Paste or write your script…")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.text3)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .allowsHitTesting(false)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.raised))

            HStack(spacing: 6) {
                Text(isID ? "\(prompter.wordCount) kata" : "\(prompter.wordCount) words")
                if prompter.wordCount > 0 {
                    // ~130 spoken words per minute.
                    Text("· ~" + FocusFormat.duration(minutes: max(1, Int((Double(prompter.wordCount) / 130).rounded(.up))), language: lang))
                }
                Spacer()
                if !viewModel.notesStore.notes.isEmpty {
                    Menu {
                        ForEach(viewModel.notesStore.filteredNotes) { note in
                            Button(note.displayTitle(language: lang)) { prompter.script = note.body }
                        }
                    } label: {
                        Label(isID ? "Ambil dari Catatan" : "Use a note", systemImage: "note.text").font(.system(size: 10.5))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(palette.text3)
        }
    }

    // MARK: Reader

    private var reader: some View {
        GeometryReader { geo in
            let lines = prompter.script
            ZStack(alignment: .top) {
                Text(lines)
                    .font(.system(size: prompter.fontSize, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .multilineTextAlignment(.center)
                    .lineSpacing(prompter.fontSize * 0.25)
                    .frame(width: geo.size.width - 24)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(GeometryReader { textGeo in
                        Color.clear
                            .onAppear { prompter.updateGeometry(contentHeight: textGeo.size.height, viewportHeight: geo.size.height) }
                            .onChange(of: textGeo.size.height) { _, h in prompter.updateGeometry(contentHeight: h, viewportHeight: geo.size.height) }
                            .onChange(of: geo.size.height) { _, vh in prompter.updateGeometry(contentHeight: textGeo.size.height, viewportHeight: vh) }
                    })
                    .padding(.top, geo.size.height * 0.35)
                    .offset(y: -prompter.offset)
                    .scaleEffect(x: prompter.isMirrored ? -1 : 1, y: 1)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .clipped()
            .overlay(alignment: .top) {
                // Reading line.
                HStack {
                    Image(systemName: "arrowtriangle.right.fill")
                    Spacer()
                    Image(systemName: "arrowtriangle.left.fill")
                }
                .font(.system(size: 7))
                .foregroundStyle(palette.accent.opacity(0.8))
                .offset(y: geo.size.height * 0.35 + prompter.fontSize * 0.5)
            }
            .overlay(alignment: .bottom) {
                if prompter.state == .finished {
                    Text(isID ? "Selesai" : "The end")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.text2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.raised))
                        .padding(.bottom, 6)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isFullscreen ? Color.black.opacity(0.0001) : palette.raised))
            .contentShape(Rectangle())
            .onTapGesture {
                readerFocused = true
                prompter.togglePlay()
            }
            .gesture(DragGesture(minimumDistance: 4).onChanged { value in
                if !prompter.isPlaying { prompter.scrub(by: -value.velocity.height / 60) }
            })
            .background(PrompterDisplayLinkHost(controller: prompter))
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 5) {
            if prompter.isEditing || !prompter.hasScript {
                Button {
                    prompter.isEditing = false
                    prompter.play()
                    readerFocused = true
                } label: {
                    Label(isID ? "Mulai" : "Start", systemImage: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(palette.accent))
                }
                .buttonStyle(.plain)
                .disabled(!prompter.hasScript)
                Spacer()
            } else {
                FocusIconButton(systemImage: "pencil", help: isID ? "Ubah naskah" : "Edit script", palette: palette) {
                    prompter.isEditing = true
                    editorFocused = true
                }
                FocusIconButton(systemImage: "backward.end.fill", help: isID ? "Ulang dari awal (R)" : "Reset (R)", palette: palette) {
                    prompter.reset()
                    readerFocused = true
                }
                FocusIconButton(systemImage: prompter.isPlaying ? "pause.fill" : "play.fill",
                                help: prompter.isPlaying ? (isID ? "Jeda (Spasi)" : "Pause (Space)") : (isID ? "Mulai (Spasi)" : "Start (Space)"),
                                palette: palette, size: 28, isOn: true) {
                    prompter.togglePlay()
                    readerFocused = true
                }
                Spacer(minLength: 2)
                FocusIconButton(systemImage: "tortoise.fill", help: isID ? "Lebih lambat (↓)" : "Slower (↓)", palette: palette) {
                    prompter.slower()
                    readerFocused = true
                }
                Text("\(prompter.speed)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.foreground)
                    .frame(width: 16)
                    .help(isID ? "Kecepatan" : "Speed")
                FocusIconButton(systemImage: "hare.fill", help: isID ? "Lebih cepat (↑)" : "Faster (↑)", palette: palette) {
                    prompter.faster()
                    readerFocused = true
                }
                Spacer(minLength: 2)
                FocusIconButton(systemImage: "textformat.size.smaller", help: isID ? "Teks lebih kecil (−)" : "Smaller text (−)", palette: palette) {
                    prompter.smallerText()
                    readerFocused = true
                }
                FocusIconButton(systemImage: "textformat.size.larger", help: isID ? "Teks lebih besar (+)" : "Larger text (+)", palette: palette) {
                    prompter.largerText()
                    readerFocused = true
                }
                FocusIconButton(systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                                help: isID ? "Cerminkan teks (M)" : "Mirror text (M)", palette: palette, isOn: prompter.isMirrored) {
                    prompter.toggleMirror()
                    readerFocused = true
                }
            }
            FocusIconButton(systemImage: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                            help: isFullscreen ? (isID ? "Keluar layar penuh (Esc)" : "Exit fullscreen (Esc)") : (isID ? "Layar penuh" : "Fullscreen"),
                            palette: palette) {
                if isFullscreen {
                    FullscreenPageController.shared.dismiss()
                } else {
                    FullscreenPageController.shared.present(.prompter, viewModel: viewModel)
                }
            }
        }
        .overlay(alignment: .top) {
            if !(prompter.isEditing || !prompter.hasScript) {
                ProgressView(value: prompter.progress)
                    .progressViewStyle(.linear)
                    .tint(palette.accent)
                    .scaleEffect(x: 1, y: 0.5)
                    .offset(y: -5)
            }
        }
    }

    // MARK: Keys

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard !(prompter.isEditing || !prompter.hasScript) else { return .ignored }
        switch press.key {
        case .space: prompter.togglePlay()
        case .upArrow: prompter.faster()
        case .downArrow: prompter.slower()
        case .escape:
            if isFullscreen { FullscreenPageController.shared.dismiss() } else { prompter.pause() }
        default:
            switch press.characters.lowercased() {
            case "r": prompter.reset()
            case "m": prompter.toggleMirror()
            case "+", "=": prompter.largerText()
            case "-": prompter.smallerText()
            case "e": prompter.isEditing = true
            default: return .ignored
            }
        }
        return .handled
    }
}

// MARK: - Display link driver (only alive while playing and on screen)

/// Hosts a `CADisplayLink` from the view's own screen, so ProMotion displays tick at 120 Hz.
/// The link exists only between `start` and `stop`; the controller stops it on pause, finish,
/// hide, or when this view leaves the window.
final class PrompterDisplayLinkView: NSView, PrompterFrameDriver {
    private var link: CADisplayLink?
    private var onFrame: (@MainActor (TimeInterval) -> Void)?
    private var pendingStart = false

    var isRunning: Bool { link != nil || pendingStart }

    func start(_ onFrame: @escaping @MainActor (TimeInterval) -> Void) {
        self.onFrame = onFrame
        guard window != nil else {
            pendingStart = true
            return
        }
        pendingStart = false
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        pendingStart = false
        link?.invalidate()
        link = nil
        onFrame = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let ts = link.timestamp
        MainActor.assumeIsolated { onFrame?(ts) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            link?.invalidate()
            link = nil
            if onFrame != nil { pendingStart = true }
        } else if pendingStart, let onFrame {
            start(onFrame)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct PrompterDisplayLinkHost: NSViewRepresentable {
    let controller: PrompterController

    func makeNSView(context: Context) -> PrompterDisplayLinkView {
        let view = PrompterDisplayLinkView()
        controller.frameDriver = view
        return view
    }

    func updateNSView(_ nsView: PrompterDisplayLinkView, context: Context) {
        if controller.frameDriver !== nsView { controller.frameDriver = nsView }
    }

    static func dismantleNSView(_ nsView: PrompterDisplayLinkView, coordinator: ()) {
        nsView.stop()
        MainActor.assumeIsolated {
            if FocusExtras.shared.prompter.frameDriver === nsView {
                FocusExtras.shared.prompter.frameDriver = nil
            }
        }
    }
}
