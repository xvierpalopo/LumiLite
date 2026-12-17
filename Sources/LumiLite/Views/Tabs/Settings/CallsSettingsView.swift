import AppKit
import LumiLiteCore
import SwiftUI

/// Settings › Sound and calls › Calls (Lumi): Microphone and Speaker as `System default` + device list,
/// "Chosen device not found", "Show device names", and "A new microphone applies from your next call".
/// Choices are CoreAudio UIDs in `callMicId` / `callSpeakerId`; `NotchViewModel.bindPeople` hands their names to
/// the WebRTC engine when a call starts. The device list is read when this card appears and refreshed by a HAL
/// listener only while it's on screen (no polling).
struct CallsSettingsView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var catalog = AudioDeviceCatalog()
    @State private var inputs: [AudioDevice] = []
    @State private var outputs: [AudioDevice] = []
    @State private var access: MicrophoneAccess = .current

    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            deviceSection(
                title: isID ? "Mikrofon" : "Microphone",
                devices: inputs,
                saved: viewModel.settings.callMicId,
                onSelect: { viewModel.settings.callMicId = $0 }
            )
            deviceSection(
                title: "Speaker",
                devices: outputs,
                saved: viewModel.settings.callSpeakerId,
                onSelect: { viewModel.settings.callSpeakerId = $0 }
            )

            if access != .granted {
                HStack(alignment: .top, spacing: 8) {
                    Text(isID ? "Izinkan akses mikrofon agar panggilan bisa memakai perangkatmu."
                              : "Allow microphone access so your devices show their names and work in calls.")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button(isID ? "Tampilkan nama perangkat" : "Show device names") { requestAccess() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.accent))
                }
            }

            Text(isID ? "Mikrofon baru berlaku mulai panggilan berikutnya." : "A new microphone applies from your next call.")
                .font(.system(size: 10))
                .foregroundStyle(palette.text3)
        }
        .onAppear {
            catalog.onChange = { syncFromCatalog() }
            catalog.startObserving()
            catalog.refresh()
            syncFromCatalog()
        }
        .onDisappear {
            catalog.stopObserving()
            catalog.onChange = nil
        }
    }

    private func syncFromCatalog() {
        inputs = catalog.inputs
        outputs = catalog.outputs
        access = .current
    }

    private func requestAccess() {
        switch MicrophoneAccess.current {
        case .notAsked:
            Task {
                _ = await SystemMicrophoneAuthorizer().requestAccess()
                access = .current
            }
        case .denied:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
        case .granted:
            access = .granted
        }
    }

    private func deviceSection(title: String, devices: [AudioDevice], saved: String, onSelect: @escaping (String) -> Void) -> some View {
        let selection = CallDeviceSelection.resolve(savedUID: saved, in: devices)
        return VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.text3)
            radioRow(isID ? "Default sistem" : "System default", selected: selection == .systemDefault) { onSelect("") }
            ForEach(devices) { device in
                radioRow(device.name, selected: selection == .device(device)) { onSelect(device.uid) }
            }
            if case .missing = selection {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.warnColor)
                    Text(isID ? "Perangkat pilihan tidak ditemukan, memakai default sistem." : "Chosen device not found. Using the system default.")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text2)
                }
                .padding(.leading, 2)
            }
        }
    }

    private func radioRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? palette.accent : palette.text3)
                Text(title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
