import LumiLiteCore
import SwiftUI

// Today, Calendar, To-do, Notes and Prompter live in `Views/Focus/`.

// MARK: - Local Deadlines Tab (Deadlist)

public struct DeadlineListTabView: View {
    let store: DeadlineStore
    let palette: ThemePalette

    @State private var title: String = ""
    @State private var hoursFromNow: Double = 2

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                TextField("New deadline title...", text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.foreground)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.raised))
                    .onSubmit { addDeadline() }

                Picker("", selection: $hoursFromNow) {
                    Text("+1h").tag(1.0)
                    Text("+2h").tag(2.0)
                    Text("+24h").tag(24.0)
                }
                .labelsHidden()
                .frame(width: 64)

                Button {
                    addDeadline()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(palette.accent))
                }
                .buttonStyle(.plain)
            }

            if store.items.isEmpty {
                Spacer()
                Text("No local deadlines added.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text2)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(store.items) { item in
                            HStack(spacing: 8) {
                                Button {
                                    store.toggle(id: item.id)
                                } label: {
                                    Image(systemName: item.isDone ? "checkmark.circle.fill" : "clock.badge.exclamationmark")
                                        .font(.system(size: 13))
                                        .foregroundStyle(item.isDone ? palette.accent : ThemePalette.danger)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .strikethrough(item.isDone)
                                        .foregroundStyle(item.isDone ? palette.text3 : palette.foreground)
                                    Text(item.dueDate.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.text2)
                                }
                                Spacer()
                                Button {
                                    store.remove(id: item.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.text3)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.raised))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func addDeadline() {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        store.add(title: cleaned, dueDate: Date().addingTimeInterval(hoursFromNow * 3600))
        title = ""
    }
}
