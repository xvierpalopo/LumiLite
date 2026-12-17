import AppKit
import LumiLiteCore
import SwiftUI

// MARK: - Shared Campus building blocks (palette-driven, no idle animation)

struct CampusSectionHeader: View {
    let title: String
    var trailing: String? = nil
    let palette: ThemePalette

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(palette.text3)
                .textCase(.uppercase)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.text3)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .padding(.horizontal, 2)
    }
}

struct CampusRowBackground: ViewModifier {
    let palette: ThemePalette
    var highlighted: Bool = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(highlighted ? palette.accent.opacity(0.16) : palette.raised)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(highlighted ? palette.accent.opacity(0.55) : Color.clear, lineWidth: 0.8)
                    )
            )
    }
}

extension View {
    func campusRow(_ palette: ThemePalette, highlighted: Bool = false) -> some View {
        modifier(CampusRowBackground(palette: palette, highlighted: highlighted))
    }
}

struct CampusChipButton: View {
    let label: String
    var systemImage: String? = nil
    var prominent: Bool = false
    let palette: ThemePalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 9, weight: .semibold))
                }
                Text(label).font(.system(size: 9.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(prominent ? palette.onAccent : palette.text2)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(prominent ? palette.accent : palette.pressed))
        }
        .buttonStyle(.plain)
    }
}

struct TABadge: View {
    let palette: ThemePalette

    var body: some View {
        Text("TA")
            .font(.system(size: 8.5, weight: .heavy))
            .foregroundStyle(palette.onAccent)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(palette.infoColor))
            .accessibilityLabel("Teaching assistant")
    }
}

struct CampusEmptyState: View {
    let systemImage: String
    let title: String
    var subtitle: String? = nil
    let palette: ThemePalette

    var body: some View {
        VStack(spacing: 5) {
            Spacer(minLength: 6)
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.text3)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(palette.foreground)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
    }
}

/// Opens a Campus URL only if it uses an explicit `http` or `https` scheme with a valid host.
func openSafeCampusURL(_ url: URL?) {
    guard let url, CampusSafeURL.isAllowed(url) else { return }
    NSWorkspace.shared.open(url)
}

struct CampusOpenLinkButton: View {
    let url: URL?
    var help: String = "Open"
    let palette: ThemePalette

    var body: some View {
        if let url, CampusSafeURL.isAllowed(url) {
            Button {
                openSafeCampusURL(url)
            } label: {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
            }
            .buttonStyle(.plain)
            .help(help)
        }
    }
}

// MARK: - Rename (Enter to save · Esc to cancel · empty goes back)

struct CourseRenamePopover: View {
    let originalName: String
    let lmsName: String
    let currentName: String
    let isID: Bool
    let palette: ThemePalette
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(isID ? "Ganti nama \(originalName)" : "Rename \(originalName)")
                .font(.system(size: 11, weight: .bold))
            TextField(isID ? "Namamu untuk \(originalName)" : "Your name for \(originalName)", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11))
                .focused($focused)
                .onSubmit { onSave(text) }
                .onExitCommand { onCancel() }
            Text(isID ? "Di \(lmsName): \(originalName)" : "On \(lmsName): \(originalName)")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            Text(isID ? "Kosongkan untuk kembali ke “\(originalName)”" : "Empty goes back to “\(originalName)”")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                if currentName != originalName {
                    Button(isID ? "Pakai nama dari \(lmsName)" : "Use \(lmsName)'s name") { onSave("") }
                        .controlSize(.small)
                }
                Spacer()
                Button(isID ? "Batal" : "Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)
                Button(isID ? "Simpan" : "Save") { onSave(text) }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.small)
            }
            Text(isID ? "Enter untuk menyimpan · Esc untuk batal" : "Enter to save · Esc to cancel")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(width: 250)
        .onAppear {
            text = currentName == originalName ? "" : currentName
            focused = true
        }
    }
}

/// Context menu shared by every course row: rename, TA, hide.
struct CourseActionsMenu: View {
    let code: String
    let name: String
    let hub: CampusHubStore
    let isID: Bool
    let lmsName: String
    let palette: ThemePalette
    let onRename: () -> Void
    let onChange: () -> Void

    var body: some View {
        let isTA = hub.customization.isTA(code: code, name: name)
        let renamed = hub.displayName(code: code, name: name) != name
        Menu {
            Button(isID ? "Ganti nama mata kuliah…" : "Rename course…", action: onRename)
            if renamed {
                Button(isID ? "Pakai nama dari \(lmsName)" : "Use \(lmsName)'s name") {
                    hub.customization.resetName(code: code, name: name)
                    onChange()
                }
            }
            Divider()
            Button(isTA
                   ? (isID ? "Kembalikan aktivitasnya ke Due" : "Bring its activities back to Due")
                   : (isID ? "Tandai TA: aktivitasnya tidak masuk Due" : "Mark TA: its activities stay off Due")) {
                hub.customization.setTA(code: code, name: name, isTA: !isTA)
                onChange()
            }
            Button(isID ? "Keluarkan dari jadwal dan Due-mu" : "Leave it out of your schedule and Due") {
                hub.customization.setHidden(code: code, name: name, hidden: true)
                onChange()
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 11.5))
                .foregroundStyle(palette.text2)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(isID ? "Atur mata kuliah" : "Course options")
    }
}

enum CampusFormat {
    static func dayTime(_ date: Date, isID: Bool) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: isID ? "id_ID" : "en_GB")
        fmt.setLocalizedDateFormatFromTemplate("EEE d MMM HH:mm")
        return fmt.string(from: date)
    }

    static func day(_ date: Date, isID: Bool, long: Bool = false) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: isID ? "id_ID" : "en_GB")
        fmt.setLocalizedDateFormatFromTemplate(long ? "EEEE d MMM" : "EEE d MMM")
        return fmt.string(from: date)
    }

    static func time(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return fmt.string(from: date)
    }

    static func synced(_ date: Date?, isID: Bool, now: Date = Date()) -> String {
        guard let date else { return isID ? "Belum pernah sinkron" : "Never synced" }
        let rel = CampusDueSections.relative(date, now: now, isID: isID)
        return isID ? "Sinkron \(rel)" : "Synced \(rel)"
    }
}
