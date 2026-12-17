import AppKit
import LumiLiteCore
import SwiftUI

/// Campus › Due: Overdue/Today/Tomorrow/This week/Later, "Exams, quizzes & labs", forum
/// discussions, Submitted, Recent grades, TA courses; Add to To-Do and Remove from Due.
struct CampusDuePage: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette

    @State private var renameTarget: AcademicDeadline?
    @State private var lastRemoved: AcademicDeadline?
    @State private var showSubmitted = false

    private var hub: CampusHubStore { viewModel.campusHub }
    private var isID: Bool { viewModel.settings.language == .id }

    var body: some View {
        let now = viewModel.currentMinuteDate
        let student = viewModel.activeLMSDeadlines
        let board = CampusDueSections.build(student, now: now)
        let teaching = hub.customization.state.teachingDeadlines(viewModel.rawLMSDeadlines)
            .filter { $0.dueDate >= now.addingTimeInterval(-86_400) }
        let forum = hub.forumPosts.filter { !$0.isAnnouncement }.prefix(3)
        let grades = hub.recentGrades(limit: 3)

        VStack(alignment: .leading, spacing: 5) {
            syncBar(now: now, openCount: board.openCount)

            if let lastRemoved {
                HStack(spacing: 6) {
                    Text(isID ? "“\(lastRemoved.title)” dihapus dari Due" : "Removed “\(lastRemoved.title)” from Due")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.text2)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    CampusChipButton(label: isID ? "Urungkan" : "Undo", palette: palette) {
                        hub.customization.restoreDeadline(id: lastRemoved.id)
                        self.lastRemoved = nil
                        viewModel.refreshCampusDerivedState()
                    }
                }
                .campusRow(palette)
            }

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 5) {
                    switch board.emptyState {
                    case .allDone:
                        CampusEmptyState(systemImage: "checkmark.seal.fill",
                                         title: isID ? "Semua deadline sudah selesai" : "Everything due is done",
                                         palette: palette)
                            .frame(height: 70)
                    case .nothingDue:
                        CampusEmptyState(systemImage: "sparkles",
                                         title: isID ? "Tidak ada deadline dalam dua minggu ke depan" : "Nothing due in the next two weeks",
                                         palette: palette)
                            .frame(height: 70)
                    case .none:
                        EmptyView()
                    }

                    ForEach(board.sections) { section in
                        CampusSectionHeader(title: section.bucket.title(isID: isID), trailing: "\(section.items.count)", palette: palette)
                        ForEach(section.items) { item in
                            deadlineRow(item, now: now, overdue: section.bucket == .overdue)
                        }
                    }

                    if !board.assessments.isEmpty {
                        CampusSectionHeader(title: isID ? "Ujian, kuis & lab" : "Exams, quizzes & labs", trailing: "\(board.assessments.count)", palette: palette)
                        ForEach(board.assessments) { item in
                            deadlineRow(item, now: now, overdue: item.dueDate < now)
                        }
                    }

                    if !forum.isEmpty {
                        CampusSectionHeader(title: isID ? "Diskusi forum" : "Forum discussions", palette: palette)
                        ForEach(Array(forum)) { post in
                            forumRow(post, now: now)
                        }
                        seeAll(.forum)
                    }

                    if !board.submitted.isEmpty {
                        Button {
                            showSubmitted.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: showSubmitted ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .bold))
                                CampusSectionHeader(title: isID ? "Sudah dikumpulkan" : "Submitted", trailing: "\(board.submitted.count)", palette: palette)
                            }
                            .foregroundStyle(palette.text3)
                        }
                        .buttonStyle(.plain)
                        if showSubmitted {
                            ForEach(board.submitted) { item in
                                deadlineRow(item, now: now, overdue: false)
                            }
                        }
                    }

                    if !grades.isEmpty {
                        HStack {
                            CampusSectionHeader(title: isID ? "Nilai terbaru" : "Recent grades", palette: palette)
                            CampusChipButton(label: hub.customization.state.gradesHidden
                                             ? (isID ? "Tampilkan nilai" : "Show grades")
                                             : (isID ? "Sembunyikan nilai" : "Hide grades"),
                                             palette: palette) {
                                hub.customization.setGradesHidden(!hub.customization.state.gradesHidden)
                            }
                        }
                        ForEach(grades) { grade in
                            CampusGradeRow(grade: grade, hub: hub, isID: isID, now: now, palette: palette)
                        }
                        seeAll(.grades)
                    }

                    if !teaching.isEmpty {
                        CampusSectionHeader(title: isID ? "Mata kuliah yang kamu asisteni (TA)" : "Courses you TA", trailing: "\(teaching.count)", palette: palette)
                        Text(isID ? "Ditandai TA: aktivitasnya tidak masuk Due dan tidak memicu pengingat." : "Marked TA: its activities stay off Due and never trigger reminders.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.text3)
                        ForEach(teaching.prefix(5)) { item in
                            deadlineRow(item, now: now, overdue: false, isTeaching: true)
                        }
                    }

                    if !hub.customization.state.dismissedDeadlineIDs.isEmpty {
                        CampusChipButton(label: isID
                                         ? "Kembalikan \(hub.customization.state.dismissedDeadlineIDs.count) yang dihapus"
                                         : "Restore \(hub.customization.state.dismissedDeadlineIDs.count) removed",
                                         systemImage: "arrow.uturn.backward", palette: palette) {
                            hub.customization.restoreAllDismissedDeadlines()
                            viewModel.refreshCampusDerivedState()
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .popover(item: $renameTarget) { item in
            CourseRenamePopover(
                originalName: item.courseName,
                lmsName: item.resolvedSourceName,
                currentName: hub.displayName(code: item.courseCode, name: item.courseName),
                isID: isID,
                palette: palette,
                onSave: { text in
                    hub.customization.rename(code: item.courseCode, name: item.courseName, to: text)
                    renameTarget = nil
                },
                onCancel: { renameTarget = nil }
            )
        }
    }

    // MARK: Rows

    private func syncBar(now: Date, openCount: Int) -> some View {
        let syncing = viewModel.unifiedSSOSyncService.isSyncing
        return HStack(spacing: 6) {
            Circle().fill(viewModel.isLMSConnected ? palette.chargeColor : palette.text3).frame(width: 5.5, height: 5.5)
            Text(openCount == 0
                 ? (isID ? "Tidak ada yang tertunda" : "Nothing open")
                 : (isID ? "\(openCount) tertunda" : "\(openCount) open"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.foreground)
            Text("· " + CampusFormat.synced(viewModel.lmsProviderLastSyncedAt, isID: isID, now: now))
                .font(.system(size: 9.5))
                .foregroundStyle(palette.text2)
                .lineLimit(1)
            Spacer(minLength: 4)
            if syncing {
                ProgressView().controlSize(.mini)
            } else {
                CampusChipButton(label: isID ? "Sinkron sekarang" : "Sync now", prominent: true, palette: palette) {
                    viewModel.triggerUnifiedCampusSSOSync()
                }
            }
        }
        .campusRow(palette)
    }

    private func deadlineRow(_ item: AcademicDeadline, now: Date, overdue: Bool, isTeaching: Bool = false) -> some View {
        let course = hub.displayName(code: item.courseCode, name: item.courseName)
        let todoTitle = "\(item.title) · \(course)"
        let inTodo = hub.customization.state.todoLinkedDeadlineIDs.contains(item.id)
            || viewModel.todoStore.items.contains { $0.title == todoTitle }
        let status: String? = {
            switch item.submissionStatus {
            case .draft: return isID ? "draf, belum dikumpulkan" : "draft, not submitted"
            case .submitted: return isID ? "terkumpul" : "submitted"
            case .graded: return isID ? "dinilai" : "graded"
            case .notSubmitted: return nil
            }
        }()
        return HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(item.isSubmitted ? palette.chargeColor : (overdue ? palette.dangerColor : palette.infoColor))
                .frame(width: 3, height: 28)
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 4) {
                    Text(item.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(item.isSubmitted ? palette.text2 : palette.foreground)
                        .lineLimit(1)
                    if isTeaching { TABadge(palette: palette) }
                }
                HStack(spacing: 3) {
                    Text(course).lineLimit(1)
                    Text("· \(item.resolvedSourceName)")
                    if let status { Text("· \(status)").foregroundStyle(item.submissionStatus == .draft ? palette.warnColor : palette.text3) }
                }
                .font(.system(size: 9.5))
                .foregroundStyle(palette.text3)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(item.isSubmitted ? (isID ? "Selesai" : "Done") : CampusDueSections.relative(item.dueDate, now: now, isID: isID))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(overdue ? palette.dangerColor : palette.foreground)
                Text(CampusFormat.dayTime(item.dueDate, isID: isID))
                    .font(.system(size: 9))
                    .foregroundStyle(palette.text3)
            }
            if !isTeaching && !item.isSubmitted {
                if inTodo {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.chargeColor)
                        .help(isID ? "Di To-Do" : "In To-Do")
                } else {
                    Button {
                        viewModel.todoStore.add(title: todoTitle, notes: item.resolvedSourceName, dueDate: item.dueDate, dueHasTime: true)
                        hub.customization.markTodoLinked(deadlineID: item.id)
                    } label: {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.text2)
                    }
                    .buttonStyle(.plain)
                    .help(isID ? "Tambah ke To-Do" : "Add to To-Do")
                }
            }
            CampusOpenLinkButton(url: item.sourceURL, help: isID ? "Buka di \(item.resolvedSourceName)" : "Open in \(item.resolvedSourceName)", palette: palette)
            CourseActionsMenu(code: item.courseCode, name: item.courseName, hub: hub, isID: isID, lmsName: item.resolvedSourceName, palette: palette,
                              onRename: { renameTarget = item },
                              onChange: { viewModel.refreshCampusDerivedState() })
            Button {
                hub.customization.dismissDeadline(id: item.id)
                lastRemoved = item
                viewModel.refreshCampusDerivedState()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(palette.text3)
            }
            .buttonStyle(.plain)
            .help(isID ? "Hapus \(item.title) dari Due" : "Remove \(item.title) from Due")
        }
        .campusRow(palette)
    }

    private func forumRow(_ post: CampusForumPost, now: Date) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "bubble.left.fill").font(.system(size: 10)).foregroundStyle(palette.infoColor)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(post.subject).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                Text("\(hub.displayName(for: post.course)) · \(post.forumName)")
                    .font(.system(size: 9.5)).foregroundStyle(palette.text3).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(post.dueDate.map { CampusDueSections.relative($0, now: now, isID: isID) }
                 ?? (isID ? "Diposting \(CampusDueSections.relative(post.postedAt, now: now, isID: true))" : "Posted \(CampusDueSections.relative(post.postedAt, now: now, isID: false))"))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(palette.text2)
            CampusOpenLinkButton(url: post.url, help: isID ? "Buka diskusinya" : "Open the discussion", palette: palette)
        }
        .campusRow(palette)
    }

    private func seeAll(_ page: CampusSubPage) -> some View {
        Button {
            hub.selectedPage = page
        } label: {
            Text(isID ? "Lihat semua" : "See all")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(palette.legibleAccent)
        }
        .buttonStyle(.plain)
        .padding(.leading, 2)
    }
}

/// One grade row with `Grade hidden ••••` support.
struct CampusGradeRow: View {
    let grade: CampusGradeItem
    let hub: CampusHubStore
    let isID: Bool
    let now: Date
    let palette: ThemePalette

    var body: some View {
        HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(grade.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.foreground).lineLimit(1)
                HStack(spacing: 3) {
                    Text(hub.displayName(for: grade.course)).lineLimit(1)
                    if let at = grade.gradedAt {
                        Text(isID ? "· dinilai \(CampusDueSections.relative(at, now: now, isID: true))" : "· graded \(CampusDueSections.relative(at, now: now, isID: false))")
                    }
                }
                .font(.system(size: 9.5))
                .foregroundStyle(palette.text3)
            }
            Spacer(minLength: 4)
            if hub.customization.state.gradesHidden {
                Text("••••")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.text3)
                    .accessibilityLabel(isID ? "Nilai disembunyikan" : "Grade hidden")
            } else {
                Text(grade.displayValue)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.legibleAccent)
            }
            CampusOpenLinkButton(url: grade.url, palette: palette)
        }
        .campusRow(palette)
    }
}
