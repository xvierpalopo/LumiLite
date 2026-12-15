import LumiLiteCore
import SwiftUI

public struct PomodoroTabView: View {
    let timer: PomodoroTimer
    let palette: ThemePalette
    let settingsStore: SettingsStore?

    public init(timer: PomodoroTimer, palette: ThemePalette, settingsStore: SettingsStore? = nil) {
        self.timer = timer
        self.palette = palette
        self.settingsStore = settingsStore
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(PomodoroPhase.allCases) { phase in
                    let selected = timer.phase == phase
                    Button {
                        timer.selectPhase(phase)
                    } label: {
                        Text(phase.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(selected ? phaseColor(phase).opacity(0.24) : palette.raised)
                            )
                            .foregroundStyle(selected ? phaseColor(phase) : palette.text2)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 20) {
                ZStack {
                    Circle()
                        .stroke(palette.raised, lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: CGFloat(timer.progress))
                        .stroke(phaseColor(timer.phase), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut(duration: 0.25), value: timer.progress)

                    Text(timer.formattedRemaining)
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.foreground)
                }
                .frame(width: 96, height: 96)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Button {
                            timer.toggleStartPause()
                        } label: {
                            Label(timer.isRunning ? "Pause" : "Start", systemImage: timer.isRunning ? "pause.fill" : "play.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(phaseColor(timer.phase)))
                                .foregroundStyle(palette.isLight ? .white : palette.onAccent)
                        }
                        .buttonStyle(.plain)

                        Button {
                            timer.reset()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(7)
                                .background(Circle().fill(palette.raised))
                                .foregroundStyle(palette.foreground)
                        }
                        .buttonStyle(.plain)

                        Button {
                            timer.skipPhase()
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(7)
                                .background(Circle().fill(palette.raised))
                                .foregroundStyle(palette.foreground)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 6) {
                        Text("Focus:")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text2)
                        ForEach([15, 25, 45], id: \.self) { mins in
                            let active = Int(timer.config.focusDuration / 60) == mins
                            Button("\(mins)m") {
                                timer.setFocusMinutes(mins)
                                settingsStore?.settings.pomodoro.focus = mins
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(active ? palette.pressed : palette.raised)
                            )
                            .foregroundStyle(active ? palette.foreground : palette.text2)
                        }
                    }

                    HStack(spacing: 5) {
                        Text("Cycle:")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text2)
                        ForEach(0..<timer.config.cyclesBeforeLongBreak, id: \.self) { idx in
                            let filled = idx < (timer.completedFocusSessions % timer.config.cyclesBeforeLongBreak)
                            Circle()
                                .fill(filled ? phaseColor(.focus) : palette.pressed)
                                .frame(width: 7, height: 7)
                        }
                        Text("(\(timer.completedFocusSessions) done)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.text3)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func phaseColor(_ phase: PomodoroPhase) -> Color {
        switch phase {
        case .focus: return palette.legibleAccent
        case .shortBreak: return palette.chargeColor
        case .longBreak: return palette.infoColor
        }
    }
}
