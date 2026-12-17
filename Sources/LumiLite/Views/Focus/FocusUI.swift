import AppKit
import LumiLiteCore
import Observation
import SwiftUI

// MARK: - Shared state for Batch 5B pages

/// App-lifetime state for To-do/Notes/Calendar/Prompter that the notch, floating note panels and the
/// fullscreen page window share. Created once by `AppDelegate`; everything here is event driven
/// (observation callbacks), never polled.
@MainActor
public final class FocusExtras {
    public static let shared = FocusExtras()

    public let prompter = PrompterController()
    public let calendarPrefs = CalendarPreferencesStore()
    public private(set) weak var viewModel: NotchViewModel?

    private init() {}

    /// Wires the auto LMS → To-do group ("Add assignments to To-Do") and floating note panels.
    public func attach(viewModel: NotchViewModel) {
        self.viewModel = viewModel
        FloatingNotesController.shared.attach(viewModel: viewModel)
        observeAssignments()
    }

    private func observeAssignments() {
        guard let viewModel else { return }
        let deadlines = withObservationTracking {
            (viewModel.settings.sceleAutoTodo, viewModel.displayLMSDeadlines, viewModel.isLMSConnected)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeAssignments() }
        }
        guard deadlines.0, deadlines.2 else { return }
        let now = Date()
        let fresh = deadlines.1
            .filter { !$0.isSubmitted && $0.dueDate > now }
            .map { TodoStore.AutoAssignment(sourceID: "\($0.campus.rawValue):\($0.id)", title: $0.title, course: $0.courseName, dueDate: $0.dueDate) }
        viewModel.todoStore.importAutoAssignments(
            fresh,
            groupName: viewModel.settings.campusProfile.lmsName(uiFacultyMode: viewModel.settings.uiFacultyMode)
        )
    }

    /// "Start working on {title}" / "Start a focus session": a focus countdown with the task as goal.
    public func startFocus(on item: TodoItem, viewModel: NotchViewModel) {
        viewModel.todoStore.startWorking(on: item.id)
        let seconds = max(60, viewModel.pomodoroTimer.config.focusDuration)
        viewModel.focusSession.mode = .timer
        viewModel.focusSession.startCountdown(seconds: seconds, goal: item.title, todoId: item.id)
        viewModel.selectPage(.timer)
    }

    public func isWorking(on item: TodoItem, viewModel: NotchViewModel) -> Bool {
        let c = viewModel.focusSession.countdown
        return c.isActive && c.todoId == item.id
    }
}

// MARK: - Small building blocks

struct FocusChip: View {
    let title: String
    var systemImage: String?
    var isOn: Bool = false
    let palette: ThemePalette
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 9.5, weight: .semibold))
                }
                Text(title).lineLimit(1)
            }
            .font(.system(size: 10.5, weight: isOn ? .semibold : .medium))
            .foregroundStyle(isOn ? palette.onAccent : (tint ?? palette.text2))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(isOn ? palette.accent : palette.raised))
        }
        .buttonStyle(.plain)
    }
}

struct FocusIconButton: View {
    let systemImage: String
    let help: String
    let palette: ThemePalette
    var size: CGFloat = 24
    var isOn: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(isOn ? palette.onAccent : palette.text2)
                .frame(width: size, height: size)
                .background(Circle().fill(isOn ? palette.accent : palette.raised))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct FocusEmptyState: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let palette: ThemePalette
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(palette.text3)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(palette.foreground)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(palette.text2)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(palette.accent))
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(12)
    }
}

/// Undo bar ("Deleted “X” · Undo"). Hides itself with a one-shot sleep, never a loop.
struct UndoToast: View {
    let message: String
    let undoTitle: String
    let palette: ThemePalette
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.foreground)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(undoTitle, action: onUndo)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.legibleAccent)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.text3)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(palette.isLight ? Color.white.opacity(0.95) : Color.black.opacity(0.85)))
        .overlay(Capsule().stroke(palette.rim, lineWidth: 0.6))
        .task(id: message) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { onDismiss() }
        }
    }
}

/// Legend mark for a calendar kind (dot / ring / square / diamond / bar).
struct KindMark: View {
    let style: CalendarKindStyle
    var size: CGFloat = 6

    var body: some View {
        let color = Color(hex: style.colorHex)
        switch style.shape {
        case .dot:
            Circle().fill(color).frame(width: size, height: size)
        case .ring:
            Circle().stroke(color, lineWidth: max(1.2, size * 0.25)).frame(width: size, height: size)
        case .square:
            RoundedRectangle(cornerRadius: size * 0.2).fill(color).frame(width: size, height: size)
        case .diamond:
            Rectangle().fill(color).frame(width: size * 0.8, height: size * 0.8).rotationEffect(.degrees(45))
        case .bar:
            Capsule().fill(color).frame(width: size * 1.8, height: max(2, size * 0.45))
        }
    }
}

extension AppLanguage {
    var isID: Bool { self == .id }
}

enum FocusFormat {
    static func time(_ date: Date, language: AppLanguage) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: language == .id ? "id_ID" : "en_GB")
        f.dateFormat = language == .id ? "HH.mm" : "HH:mm"
        return f.string(from: date)
    }

    static func range(_ start: Date, _ end: Date?, language: AppLanguage) -> String {
        guard let end else { return time(start, language: language) }
        return "\(time(start, language: language))–\(time(end, language: language))"
    }

    static func day(_ date: Date, language: AppLanguage, style: String = "EEE d MMM") -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: language == .id ? "id_ID" : "en_GB")
        f.dateFormat = style
        return f.string(from: date)
    }

    static func duration(minutes: Int, language: AppLanguage) -> String {
        let h = minutes / 60, m = minutes % 60
        if h > 0 && m > 0 { return language == .id ? "\(h) j \(m) mnt" : "\(h)h \(m)m" }
        if h > 0 { return language == .id ? "\(h) jam" : "\(h)h" }
        return language == .id ? "\(m) mnt" : "\(m) min"
    }
}
