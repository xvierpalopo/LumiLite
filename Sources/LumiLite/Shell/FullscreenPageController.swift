import AppKit
import LumiLiteCore
import Observation
import SwiftUI

/// Lumi's page "fullscreen" (Calendar, Prompter, Settings): a large borderless panel over the current screen.
/// Esc or the exit button closes it; closing tears down its content (and the prompter's display link).
@MainActor
@Observable
final class FullscreenPageController: NSObject, NSWindowDelegate {
    enum Page: Equatable { case calendar, prompter, settings }

    static let shared = FullscreenPageController()

    private(set) var presented: Page?
    @ObservationIgnored private var panel: FullscreenPagePanel?

    func present(_ page: Page, viewModel: NotchViewModel) {
        dismiss()
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = (screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)).insetBy(dx: 40, dy: 30)
        let panel = FullscreenPagePanel(
            contentRect: frame,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.dismiss() }
        panel.contentView = NSHostingView(rootView: FullscreenPageContent(viewModel: viewModel, page: page))
        panel.setFrame(frame, display: true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.panel = panel
        presented = page
    }

    func dismiss() {
        guard let panel else { return }
        self.panel = nil
        panel.delegate = nil
        panel.contentView = nil // releases the SwiftUI tree → display link dismantled
        panel.close()
        presented = nil
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            panel?.contentView = nil
            panel = nil
            presented = nil
        }
    }
}

final class FullscreenPagePanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

private struct FullscreenPageContent: View {
    @Bindable var viewModel: NotchViewModel
    let page: FullscreenPageController.Page
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = ThemePalette.resolve(settings: viewModel.settings, accent: viewModel.effectiveAccentColor, systemColorScheme: colorScheme)
        Group {
            switch page {
            case .calendar:
                CalendarTabView(viewModel: viewModel, palette: palette, isFullscreen: true)
            case .prompter:
                PrompterSurface(viewModel: viewModel, palette: palette, isFullscreen: true)
            case .settings:
                SettingsTabView(viewModel: viewModel, palette: palette, isFullscreen: true)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 34)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if viewModel.settings.theme == .glass {
                LiquidGlassBackdropView(isLight: palette.isLight, usesClearFallbackMaterial: false)
            } else {
                (palette.isLight ? Color(hex: "#f6f6f8") : Color.black).opacity(0.96)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
