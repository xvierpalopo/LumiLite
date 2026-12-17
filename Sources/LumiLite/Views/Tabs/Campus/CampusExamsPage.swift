import AppKit
import LumiLiteCore
import SwiftUI

/// Campus › Exams (SIBANGKU, Fasilkom UI only): seat, room, building, time, topics from the
/// course plan, nearest-exam highlight with countdown, seat map link and "Read again".
struct CampusExamsPage: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var expanded: Set<String> = []

    private var hub: CampusHubStore { viewModel.campusHub }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        let now = viewModel.currentMinuteDate
        let seats = hub.sibangku?.seats ?? []
        let period = hub.examPeriod(now: now)
        let upcoming = seats.filter { $0.status(now: now) != .past }
        let next = SibangkuParser.nextSeat(seats, now: now)

        VStack(alignment: .leading, spacing: 5) {
            statusBar(period: period, seats: seats, now: now)

            if case .failed(let message) = hub.sibangkuState {
                Text(isID ? "Tidak bisa membuka SIBANGKU · \(message)" : "Could not open SIBANGKU · \(message)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.dangerColor)
                    .lineLimit(2)
                    .campusRow(palette)
            }

            if hub.sibangku == nil {
                connectCard
            } else if seats.isEmpty || upcoming.isEmpty && period == nil {
                CampusEmptyState(
                    systemImage: "chair",
                    title: isID ? "Belum ada bangku ujian di SIBANGKU" : "No exam seats on SIBANGKU yet",
                    subtitle: isID ? "Bangku dan ruanganmu untuk UTS dan UAS, begitu keluar." : "Your seat and room for UTS and UAS, the moment they are out.",
                    palette: palette
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        if let next {
                            nextExamCard(next, now: now, kind: period?.kind)
                        }
                        ForEach(SibangkuParser.groupByDay(seats)) { group in
                            CampusSectionHeader(title: CampusFormat.day(group.day, isID: isID, long: true),
                                                trailing: group.seats.count == 1 ? (isID ? "1 ujian" : "1 exam") : (isID ? "\(group.seats.count) ujian" : "\(group.seats.count) exams"),
                                                palette: palette)
                            ForEach(group.seats) { seat in
                                seatRow(seat, now: now, kind: period?.kind, highlighted: seat.id == next?.id)
                            }
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
        // Lumi `fresh`: seeing the page clears the dot; a sync that lands while it is open counts as seen.
        .onAppear { hub.markExamsSeen() }
        .onChange(of: hub.isExamsFresh) { _, fresh in
            if fresh { hub.markExamsSeen() }
        }
    }

    private func statusBar(period: ExamPeriod?, seats: [SibangkuExamSeat], now: Date) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "chair.fill").font(.system(size: 10)).foregroundStyle(palette.legibleAccent)
            VStack(alignment: .leading, spacing: 1) {
                Text(period.map { $0.kind.title(isID: isID) } ?? (isID ? "Bangku ujian SIBANGKU" : "SIBANGKU exam seats"))
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(palette.foreground)
                Group {
                    if let checked = hub.sibangku?.checkedAt {
                        Text(isID ? "Dibaca dari SIBANGKU \(CampusDueSections.relative(checked, now: now, isID: true))"
                                  : "Read from SIBANGKU \(CampusDueSections.relative(checked, now: now, isID: false))")
                    } else {
                        Text(isID ? "Sign in untuk memantau bangku ujian" : "Sign in to watch for exam seats")
                    }
                }
                .font(.system(size: 9.5))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if hub.sibangkuState == .loading || viewModel.unifiedSSOSyncService.isSyncing {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text(isID ? "Membuka SIBANGKU…" : "Opening SIBANGKU…").font(.system(size: 9.5)).foregroundStyle(palette.text2)
                }
            } else {
                CampusChipButton(label: hub.sibangku == nil ? (isID ? "Hubungkan" : "Connect") : (isID ? "Baca lagi" : "Read again"),
                                 systemImage: "arrow.clockwise",
                                 prominent: hub.sibangku == nil || hub.sibangkuState == .needsSignIn,
                                 palette: palette) {
                    viewModel.triggerUnifiedCampusSSOSync()
                }
            }
        }
        .campusRow(palette)
    }

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(hub.sibangkuState == .needsSignIn
                 ? (isID ? "SIBANGKU perlu sign in" : "SIBANGKU needs a sign-in")
                 : (isID ? "Bangku ujianmu dari SIBANGKU" : "Your exam seats from SIBANGKU"))
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(palette.foreground)
            Text(isID
                 ? "Hari, ruangan, dan bangku tiap ujian, beserta materinya. Dibaca lewat jendela SSO UI sementara yang langsung ditutup setelah selesai."
                 : "The day, room and seat for each exam, and what it covers. Read through a temporary SSO UI window that closes as soon as it's done.")
                .font(.system(size: 10))
                .foregroundStyle(palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            Text(isID ? "Password hanya diketik di sso.ui.ac.id. Tidak disimpan." : "Typed only into sso.ui.ac.id. Not saved.")
                .font(.system(size: 9.5))
                .foregroundStyle(palette.text3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .campusRow(palette)
    }

    private func nextExamCard(_ seat: SibangkuExamSeat, now: Date, kind: ExamPeriodKind?) -> some View {
        let ongoing = seat.status(now: now) == .ongoing
        return VStack(alignment: .leading, spacing: 3) {
            Text(ongoing ? (isID ? "Ujian sedang berlangsung" : "Exam in progress") : (isID ? "Ujian berikutnya" : "Next exam"))
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(palette.legibleAccent)
                .textCase(.uppercase)
            HStack(alignment: .firstTextBaseline) {
                Text(hub.displayName(code: "", name: seat.course))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(ongoing ? (isID ? "Sekarang" : "Now") : CampusDueSections.relative(seat.start, now: now, isID: isID))
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .foregroundStyle(palette.legibleAccent)
            }
            Text(seatLine(seat))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(palette.text2)
        }
        .campusRow(palette, highlighted: true)
    }

    private func seatLine(_ seat: SibangkuExamSeat) -> String {
        var parts: [String] = []
        parts.append(seat.isTimed ? "\(CampusFormat.day(seat.start, isID: isID)) \(CampusFormat.time(seat.start))–\(CampusFormat.time(seat.end))" : CampusFormat.day(seat.start, isID: isID))
        if !seat.room.isEmpty { parts.append((isID ? "Ruang " : "Room ") + seat.room) }
        if !seat.seat.isEmpty { parts.append((isID ? "Bangku " : "Seat ") + seat.seat) }
        return parts.joined(separator: " · ")
    }

    private func seatRow(_ seat: SibangkuExamSeat, now: Date, kind: ExamPeriodKind?, highlighted: Bool) -> some View {
        let status = seat.status(now: now)
        let topics = hub.examTopics(for: seat, kind: kind)
        let isOpen = expanded.contains(seat.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 8) {
                Text(seat.isTimed ? CampusFormat.time(seat.start) : (isID ? "—" : "—"))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(status == .past ? palette.text3 : palette.legibleAccent)
                    .frame(width: 40, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(hub.displayName(code: "", name: seat.course))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(status == .past ? palette.text2 : palette.foreground)
                            .lineLimit(1)
                        if !seat.classLabel.isEmpty {
                            Text(seat.classLabel).font(.system(size: 9, weight: .bold)).foregroundStyle(palette.text3)
                        }
                        if status == .past {
                            Text(isID ? "selesai" : "done").font(.system(size: 9)).foregroundStyle(palette.text3)
                        }
                    }
                    HStack(spacing: 10) {
                        label(isID ? "Bangku" : "Seat", seat.seat.isEmpty ? "—" : seat.seat)
                        label(isID ? "Ruang" : "Room", seat.room.isEmpty ? "—" : seat.room)
                    }
                    if !seat.building.isEmpty {
                        Text(seat.building).font(.system(size: 9.5)).foregroundStyle(palette.text3)
                    }
                    if !seat.isTimed {
                        Text(isID ? "(waktu tidak tercantum)" : "(time not listed)").font(.system(size: 9.5)).foregroundStyle(palette.text3)
                    }
                }
                Spacer(minLength: 0)
            }

            if isOpen {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isID ? "Materi" : "Topics").font(.system(size: 9.5, weight: .bold)).foregroundStyle(palette.text3)
                    if topics.isEmpty {
                        Text(isID ? "Tidak ada topik di rencana mata kuliah" : "No topics found in the course plan")
                            .font(.system(size: 9.5)).foregroundStyle(palette.text3)
                    } else {
                        ForEach(Array(topics.enumerated()), id: \.offset) { _, topic in
                            Text("• \(topic)").font(.system(size: 9.5)).foregroundStyle(palette.text2)
                        }
                    }
                }
                .padding(.leading, 48)
            }

            HStack(spacing: 5) {
                Spacer().frame(width: 40)
                CampusChipButton(label: isOpen ? (isID ? "Lebih sedikit" : "Show less") : (isID ? "Materi" : "Topics"),
                                 systemImage: isOpen ? "chevron.up" : "list.bullet", palette: palette) {
                    if isOpen { expanded.remove(seat.id) } else { expanded.insert(seat.id) }
                }
                if let map = seat.seatMapURL, CampusSafeURL.isAllowed(map) {
                    CampusChipButton(label: isID ? "Peta bangku" : "Seat map", systemImage: "map", palette: palette) {
                        openSafeCampusURL(map)
                    }
                    .help(isID ? "Buka peta bangku di SIBANGKU" : "Open the seat map on SIBANGKU")
                }
            }
        }
        .campusRow(palette, highlighted: highlighted)
    }

    private func label(_ title: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Text(title).font(.system(size: 9.5)).foregroundStyle(palette.text3)
            Text(value).font(.system(size: 10, weight: .bold)).foregroundStyle(palette.foreground)
        }
    }
}
