import AppKit

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let viewModel = NotchViewModel()
    private var notchController: NotchWindowController?
    private var statusItem: NSStatusItem?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        viewModel.startMonitors()
        FocusExtras.shared.attach(viewModel: viewModel)

        let controller = NotchWindowController(viewModel: viewModel)
        controller.show()
        self.notchController = controller

        setupStatusItem()

        if !viewModel.settings.hasCompletedCampusOnboarding {
            DispatchQueue.main.async { [weak self] in
                self?.notchController?.expandNotch()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        viewModel.stopMonitors()
        notchController?.close()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Lumi Lite")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: "Toggle Notch", action: #selector(toggleNotch), keyEquivalent: "l")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let refreshWeatherItem = NSMenuItem(title: "Refresh Rain Forecast", action: #selector(refreshWeather), keyEquivalent: "r")
        refreshWeatherItem.target = self
        menu.addItem(refreshWeatherItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Lumi Lite", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    @objc private func toggleNotch() {
        notchController?.toggleExpanded()
    }

    @objc private func refreshWeather() {
        Task { @MainActor in
            await viewModel.weatherMonitor.refresh(force: true)
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
