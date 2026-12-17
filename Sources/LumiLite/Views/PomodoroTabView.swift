import LumiLiteCore
import SwiftUI

// MARK: - Focus › Timer (Lumi `FP`): Timer | Pomodoro | Stopwatch

public struct FocusTimerTabView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    public init(viewModel: NotchViewModel, palette: ThemePalette) {
        self.viewModel = viewModel
        self.palette = palette
    }

    private var focus: FocusSessionCoordinator { viewModel.focusSession }
    private var isID: Bool { viewModel.settings.language == .id }

    public var body: some View {
        VStack(spacing: 8) {
            FocusSegmented(
                options: FocusTimerMode.allCases.map { ($0, $0.title(isID: isID)) },
                selection: Binding(get: { focus.mode }, set: { focus.mode = $0 }),
                palette: palette
            )
            .frame(maxWidth: 280)

            Group {
                switch focus.mode {
                case .timer:
                    CountdownModeView(viewModel: viewModel, palette: palette)
                case .pomodoro:
                    PomodoroModeView(viewModel: viewModel, palette: palette)
                case .stopwatch:
                    StopwatchModeView(viewModel: viewModel, palette: palette)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Mode 1: Timer (countdown)

private struct CountdownModeView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var goal: String = ""
    @State private var goalTodoId: UUID?
    @State private var minutesText: String = ""
    @State private var secondsText: String = ""

    private var focus: FocusSessionCoordinator { viewModel.focusSession }
    /// Lumi shows the idle dial here while a Pomodoro owns the shared slot (`timer: pomo ? null : n`).
    private var countdown: CountdownTimerEngine { focus.countdown }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            FocusRing(
                fraction: countdown.fractionRemaining,
                size: 132,
                stroke: 7,
                color: palette.legibleAccent,
                track: palette.raised
            ) {
                VStack(spacing: 2) {
                    StaticDigits(countdown.formattedRemaining, size: 30, color: palette.foreground)
                    Text(countdown.statusText(isID: isID).uppercased())
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(palette.text3)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                if countdown.isActive {
                    runningSide
                } else {
                    setupSide
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
    }

    private var setupSide: some View {
        VStack(alignment: .leading, spacing: 8) {
            GoalCombobox(
                text: $goal,
                selectedTodoId: $goalTodoId,
                placeholder: isID ? "Target untuk timer ini (opsional)" : "Goal for this timer (optional)",
                suggestions: FocusSessionCoordinator.todoSuggestions(viewModel.todoStore.items),
                maxLength: 80,
                palette: palette,
                isID: isID,
                onSubmit: {}
            )

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(CountdownTimerEngine.presetMinutes, id: \.self) { mins in
                    Button {
                        start(seconds: TimeInterval(mins * 60))
                    } label: {
                        Text(isID ? "\(mins) menit" : "\(mins) min")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                            .foregroundStyle(palette.foreground)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 5) {
                DigitField(text: $minutesText, placeholder: "0", maxValue: 999, accessibility: isID ? "Menit" : "Minutes", palette: palette, onSubmit: submitManual)
                Text(isID ? "mnt" : "min").font(.system(size: 11)).foregroundStyle(palette.text2)
                DigitField(text: $secondsText, placeholder: "0", maxValue: 59, accessibility: isID ? "Detik" : "Seconds", palette: palette, onSubmit: submitManual)
                Text(isID ? "dtk" : "sec").font(.system(size: 11)).foregroundStyle(palette.text2)
                Spacer(minLength: 4)
                PillButton(title: isID ? "Mulai" : "Start", palette: palette, prominent: true, disabled: manualSeconds <= 0, action: submitManual)
            }
        }
    }

    private var runningSide: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let goal = countdown.goal {
                VStack(alignment: .leading, spacing: 1) {
                    Text(isID ? "Target" : "Goal")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text3)
                    Text(goal)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(2)
                        .help(goal)
                }
            }
            HStack(spacing: 6) {
                PillButton(
                    title: countdown.isPaused ? (isID ? "Lanjut" : "Resume") : (isID ? "Jeda" : "Pause"),
                    palette: palette,
                    prominent: true
                ) {
                    if countdown.isPaused { focus.resumeTimed() } else { focus.pauseTimed() }
                    viewModel.soundPlayer.play(.toggle, settings: viewModel.settings)
                }
                PillButton(title: isID ? "Batal" : "Cancel", palette: palette) {
                    focus.cancelTimed()
                    viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                }
            }
        }
    }

    private var manualSeconds: TimeInterval {
        CountdownTimerEngine.manualTotalSeconds(minutesText: minutesText, secondsText: secondsText)
    }

    private func submitManual() {
        guard manualSeconds > 0 else { return }
        start(seconds: manualSeconds)
    }

    private func start(seconds: TimeInterval) {
        guard focus.startCountdown(seconds: seconds, goal: goal, todoId: goalTodoId) else { return }
        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
        goal = ""
        goalTodoId = nil
        minutesText = ""
        secondsText = ""
    }
}

// MARK: - Mode 2: Pomodoro

private struct PomodoroModeView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    private var focus: FocusSessionCoordinator { viewModel.focusSession }
    private var timer: PomodoroTimer { viewModel.pomodoroTimer }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        if timer.isActive {
            running
        } else {
            setup
        }
    }

    private var setup: some View {
        let lengths = viewModel.settings.pomodoro
        let isDefault = lengths == PomodoroSettings()
        return VStack(alignment: .leading, spacing: 8) {
            GoalCombobox(
                text: Binding(get: { timer.task }, set: { timer.task = String($0.prefix(80)) }),
                selectedTodoId: .constant(nil),
                placeholder: isID ? "Kamu lagi mengerjakan apa?" : "What are you working on?",
                suggestions: FocusSessionCoordinator.todoSuggestions(viewModel.todoStore.items),
                maxLength: 80,
                palette: palette,
                isID: isID,
                onSubmit: startFocus
            )

            HStack(spacing: 6) {
                lengthBox(isID ? "Focus" : "Focus", unit: isID ? "mnt" : "min", help: isID ? "Menit focus" : "Focus minutes", value: lengths.focus) { v in
                    viewModel.settingsStore.settings.pomodoro.focus = v
                }
                lengthBox("Break", unit: isID ? "mnt" : "min", help: isID ? "Menit break" : "Break minutes", value: lengths.short) { v in
                    viewModel.settingsStore.settings.pomodoro.short = v
                }
                lengthBox(isID ? "Break panjang" : "Long break", unit: isID ? "mnt" : "min", help: isID ? "Menit break panjang" : "Long break minutes", value: lengths.long) { v in
                    viewModel.settingsStore.settings.pomodoro.long = v
                }
                lengthBox(isID ? "Break panjang setiap" : "Long break every", unit: isID ? "Session" : "sessions", help: isID ? "Session focus sebelum break panjang" : "Focus sessions before a long break", value: lengths.every) { v in
                    viewModel.settingsStore.settings.pomodoro.every = v
                }
            }

            HStack(spacing: 8) {
                PillButton(title: isID ? "Mulai focus" : "Start focus", palette: palette, prominent: true, action: startFocus)
                if !isDefault {
                    Button(isID ? "Reset" : "Reset") {
                        viewModel.settingsStore.settings.pomodoro = PomodoroSettings()
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.text2)
                    .help(isID
                          ? "Kembali ke 25 menit focus · 5 menit break · 15 menit break panjang setiap 4"
                          : "Back to 25 min focus · 5 min break · 15 min long break every 4")
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 6)
    }

    private func lengthBox(_ name: String, unit: String, help: String, value: Int, onCommit: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name)
                .font(.system(size: 10))
                .foregroundStyle(palette.text3)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            HStack(spacing: 3) {
                PomodoroNumberField(value: value, range: 1...999, palette: palette, help: "\(help) (1 \(isID ? "sampai" : "to") 999)", onCommit: onCommit)
                Text(unit)
                    .font(.system(size: 10))
                    .foregroundStyle(palette.text3)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var running: some View {
        let phaseKey = "\(timer.phase.rawValue)-\(timer.completedFocusSessions)"
        return HStack(alignment: .center, spacing: 16) {
            FocusRing(
                fraction: timer.fractionRemaining,
                size: 76,
                stroke: 6,
                color: phaseColor,
                track: palette.raised
            ) {
                StaticDigits(timer.formattedRemaining, size: 18, color: palette.foreground)
            }
            .id(phaseKey)
            .transition(.scale(scale: 0.85).combined(with: .opacity))

            VStack(alignment: .leading, spacing: 7) {
                Text(timer.statusLine(isID: isID))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(phaseColor)
                    .id("label-\(phaseKey)")
                    .transition(.opacity)
                if !timer.task.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text(timer.task)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    PillButton(
                        title: timer.isPaused ? (isID ? "Lanjut" : "Resume") : (isID ? "Jeda" : "Pause"),
                        palette: palette,
                        prominent: true
                    ) {
                        if timer.isPaused { focus.resumeTimed() } else { focus.pauseTimed() }
                        viewModel.soundPlayer.play(.toggle, settings: viewModel.settings)
                    }
                    PillButton(title: isID ? "Lewati" : "Skip", palette: palette) {
                        focus.skipPomodoroPhase()
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    }
                    PillButton(title: isID ? "Berhenti" : "Stop", palette: palette, tint: palette.dangerColor) {
                        focus.cancelTimed()
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: phaseKey)
    }

    private var phaseColor: Color {
        switch timer.phase {
        case .focus: return palette.legibleAccent
        case .shortBreak: return palette.chargeColor
        case .longBreak: return palette.infoColor
        }
    }

    private func startFocus() {
        focus.startPomodoro()
        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
    }
}

// MARK: - Mode 3: Stopwatch

private struct StopwatchModeView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    /// Display refresh lives only while this page is visible and the stopwatch runs.
    @State private var ticker = VisibleTicker()

    private var focus: FocusSessionCoordinator { viewModel.focusSession }
    private var sw: StopwatchEngine { focus.stopwatch }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        let now = ticker.now
        let elapsed = sw.elapsed(at: sw.isRunning ? now : Date())
        VStack(spacing: 8) {
            if !sw.isRunning && elapsed == 0 {
                GoalCombobox(
                    text: Binding(get: { viewModel.pomodoroTimer.task }, set: { viewModel.pomodoroTimer.task = String($0.prefix(80)) }),
                    selectedTodoId: .constant(nil),
                    placeholder: isID ? "Kamu lagi mengerjakan apa?" : "What are you working on?",
                    suggestions: FocusSessionCoordinator.todoSuggestions(viewModel.todoStore.items),
                    maxLength: 80,
                    palette: palette,
                    isID: isID,
                    onSubmit: toggle
                )
                .frame(maxWidth: 300)
            } else if !viewModel.pomodoroTimer.task.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(viewModel.pomodoroTimer.task)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }

            StaticDigits(FocusTimeFormat.stopwatch(elapsed), size: 34, color: palette.foreground)

            HStack(spacing: 8) {
                PillButton(
                    title: sw.isRunning ? (isID ? "Putaran" : "Lap") : "Reset",
                    palette: palette,
                    disabled: !sw.isRunning && elapsed == 0
                ) {
                    focus.lapOrResetStopwatch()
                    viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                }
                PillButton(
                    title: sw.isRunning ? (isID ? "Berhenti" : "Stop") : (isID ? "Mulai" : "Start"),
                    palette: palette,
                    prominent: true,
                    action: toggle
                )
            }

            if !sw.laps.isEmpty {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(sw.lapRows, id: \.number) { row in
                            HStack {
                                Text(isID ? "Putaran \(row.number)" : "Lap \(row.number)")
                                    .foregroundStyle(palette.text2)
                                Spacer()
                                Text(FocusTimeFormat.stopwatch(row.split))
                                    .monospacedDigit()
                                    .foregroundStyle(palette.foreground)
                            }
                            .font(.system(size: 11))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                        }
                    }
                }
                .frame(maxWidth: 260, maxHeight: 60)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { ticker.setActive(sw.isRunning) }
        .onDisappear { ticker.setActive(false) }
        .onChange(of: sw.isRunning) { _, running in ticker.setActive(running) }
    }

    private func toggle() {
        focus.toggleStopwatch()
        viewModel.soundPlayer.play(.toggle, settings: viewModel.settings)
    }
}

/// A display ticker that exists only while explicitly active (visible + running). Never runs idle.
@MainActor
@Observable
final class VisibleTicker {
    var now = Date()
    @ObservationIgnored private var timer: Timer?

    func setActive(_ active: Bool, interval: TimeInterval = 1.0 / 20.0) {
        if active {
            guard timer == nil else { return }
            now = Date()
            let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.now = Date() }
            }
            t.tolerance = interval * 0.3
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
            now = Date()
        }
    }

    var isActive: Bool { timer != nil }
}

// MARK: - Shared building blocks

/// Digits that update in place: monospaced and with animations disabled (no slide-up per second).
struct StaticDigits: View {
    let text: String
    let size: CGFloat
    let color: Color

    init(_ text: String, size: CGFloat, color: Color) {
        self.text = text
        self.size = size
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }
}

struct FocusRing<Center: View>: View {
    let fraction: Double
    let size: CGFloat
    let stroke: CGFloat
    let color: Color
    let track: Color
    @ViewBuilder let center: () -> Center

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: stroke)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(fraction, 0), 1)))
                .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.9), value: fraction)
            center()
        }
        .frame(width: size, height: size)
    }
}

struct FocusSegmented<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    let palette: ThemePalette
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let active = value == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { selection = value }
                } label: {
                    Text(title)
                        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? palette.foreground : palette.text2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 22)
                        .background {
                            if active {
                                Capsule().fill(palette.pressed).matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(palette.raised))
    }
}

struct PillButton: View {
    let title: String
    let palette: ThemePalette
    var prominent: Bool = false
    var tint: Color? = nil
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(Capsule().fill(prominent ? palette.accent : palette.raised))
                .foregroundStyle(prominent ? palette.onAccent : (tint ?? palette.foreground))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }
}

/// Numeric-only field (Lumi `inputMode=numeric`, 3 digits, clamp on blur).
struct DigitField: View {
    @Binding var text: String
    let placeholder: String
    let maxValue: Int
    let accessibility: String
    let palette: ThemePalette
    let onSubmit: () -> Void

    var body: some View {
        TextField(placeholder, text: Binding(
            get: { text },
            set: { text = CountdownTimerEngine.digitsOnly($0, maxLength: 3) }
        ))
        .textFieldStyle(.plain)
        .multilineTextAlignment(.center)
        .font(.system(size: 12, weight: .semibold))
        .monospacedDigit()
        .frame(width: 38, height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(palette.raised))
        .foregroundStyle(palette.foreground)
        .accessibilityLabel(accessibility)
        .onSubmit {
            if let v = Int(text), v > maxValue { text = String(maxValue) }
            onSubmit()
        }
        .onChange(of: text) { _, newValue in
            if let v = Int(newValue), v > maxValue { text = String(maxValue) }
        }
    }
}

/// Lumi `MP`: commits valid values while typing, clamps on submit; ↑/↓ step by 1.
struct PomodoroNumberField: View {
    let value: Int
    let range: ClosedRange<Int>
    let palette: ThemePalette
    let help: String
    let onCommit: (Int) -> Void

    @State private var draft: String?

    var body: some View {
        TextField("", text: Binding(
            get: { draft ?? String(value) },
            set: { newValue in
                let digits = CountdownTimerEngine.digitsOnly(newValue, maxLength: 3)
                draft = digits
                if let v = Int(digits), range.contains(v) { onCommit(v) }
            }
        ))
        .textFieldStyle(.plain)
        .font(.system(size: 12.5, weight: .semibold))
        .monospacedDigit()
        .frame(width: 30)
        .foregroundStyle(palette.foreground)
        .help(help)
        .onSubmit { commitDraft() }
        .onKeyPress(.upArrow) { step(1); return .handled }
        .onKeyPress(.downArrow) { step(-1); return .handled }
        .onDisappear { commitDraft() }
    }

    private func commitDraft() {
        if let draft, let v = Int(draft) {
            onCommit(min(range.upperBound, max(range.lowerBound, v)))
        }
        draft = nil
    }

    private func step(_ delta: Int) {
        draft = nil
        onCommit(min(range.upperBound, max(range.lowerBound, value + delta)))
    }
}

/// Lumi `rN` combobox: free text + chevron "Pick from your to-dos" list of open to-dos.
struct GoalCombobox: View {
    @Binding var text: String
    @Binding var selectedTodoId: UUID?
    let placeholder: String
    let suggestions: [TodoItem]
    let maxLength: Int
    let palette: ThemePalette
    let isID: Bool
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            TextField(placeholder, text: Binding(
                get: { text },
                set: {
                    text = String($0.prefix(maxLength))
                    if let id = selectedTodoId, suggestions.first(where: { $0.id == id })?.title != text {
                        selectedTodoId = nil
                    }
                }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(palette.foreground)
            .onSubmit(onSubmit)

            if !suggestions.isEmpty {
                Menu {
                    Section(isID ? "Saran" : "Suggestions") {
                        ForEach(suggestions) { todo in
                            Button {
                                text = String(todo.title.prefix(maxLength))
                                selectedTodoId = todo.id
                            } label: {
                                if todo.title == text {
                                    Label(todo.title, systemImage: "checkmark")
                                } else {
                                    Text(todo.title)
                                }
                            }
                            .help("\(todo.title) · \(isID ? "dari daftar To-do-mu" : "from your to-do list")")
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.text2)
                        .frame(width: 18, height: 18)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(isID ? "Pilih dari To-do-mu" : "Pick from your to-dos")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
    }
}
