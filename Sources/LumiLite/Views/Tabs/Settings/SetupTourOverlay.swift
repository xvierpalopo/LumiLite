import LumiLiteCore
import SwiftUI

/// Settings › General › Setup guide › Tour. A small card over the expanded island; each step opens its page live
/// behind it (`NotchViewModel.advanceTour`). Static view: no timers or repeating animations.
struct SetupTourOverlay: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    var body: some View {
        if let tour = viewModel.setupTour {
            let isID = viewModel.settings.language == .id
            let step = tour.step
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Image(systemName: step.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(palette.accent))
                    Text(step.title(isID: isID))
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    if step.isLumiLiteExtra {
                        Text("Lumi Lite")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(palette.accent.opacity(0.16)))
                    }
                    Spacer(minLength: 0)
                    Button {
                        viewModel.endTour()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.text3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isID ? "Tutup tur" : "Close tour")
                }
                Text(step.body(isID: isID))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text("\(tour.index + 1) / \(tour.count)")
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.text3)
                    Spacer(minLength: 0)
                    if !tour.isFirst {
                        Button(isID ? "Kembali" : "Back") { viewModel.backTour() }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.foreground)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(palette.pressed))
                    }
                    Button(tour.isLast ? (isID ? "Selesai" : "Done") : (isID ? "Lanjut" : "Next")) { viewModel.advanceTour() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.accent))
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(palette.raised)
                    .shadow(color: .black.opacity(0.28), radius: 10, y: 3)
            )
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(palette.rim, lineWidth: 0.7))
            .padding(.horizontal, 14)
            .padding(.bottom, 52)
            .transition(.opacity)
        }
    }
}
