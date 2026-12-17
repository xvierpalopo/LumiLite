import AppKit
import LumiLiteCore
import SwiftUI

public struct ExpandedNotchView: View {
    @Bindable var viewModel: NotchViewModel
    let palette: ThemePalette
    let contentTop: CGFloat

    @Namespace private var dockNamespace
    @State private var isDraggingTopBar = false
    @State private var pinRipple = true

    private let onDragBegan: ((CGPoint) -> Void)?
    private let onDragChanged: ((CGPoint) -> Void)?
    private let onDragEnded: ((CGPoint) -> Void)?

    public init(
        viewModel: NotchViewModel,
        palette: ThemePalette,
        contentTop: CGFloat,
        onDragBegan: ((CGPoint) -> Void)? = nil,
        onDragChanged: ((CGPoint) -> Void)? = nil,
        onDragEnded: ((CGPoint) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.palette = palette
        self.contentTop = contentTop
        self.onDragBegan = onDragBegan
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
    }

    public var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if contentTop > 0 {
                    Color.clear
                        .frame(height: contentTop)
                }

                // Layer 1: Top Bar (.xtop)
                topBar
                headerChips

                if viewModel.isShowingCampusOnboarding {
                    CampusOnboardingView(viewModel: viewModel, palette: palette)
                        .transition(.opacity)
                } else {
                    // People: persistent call / voice bar on every page while live (Batch 5D)
                    CallStatusBar(people: viewModel.peopleCoordinator, palette: palette, isID: viewModel.settings.language == .id) {
                        if let gid = viewModel.peopleCoordinator.calls.room.groupId {
                            viewModel.selectPage(.groups)
                            Task { await viewModel.peopleCoordinator.open(.group(gid)) }
                        } else if let peer = viewModel.peopleCoordinator.calls.call.peer {
                            viewModel.selectPage(.friends)
                            Task { await viewModel.peopleCoordinator.open(.direct(peer)) }
                        }
                    }
                    .padding(.horizontal, 18)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(ThemePalette.charge.opacity(viewModel.hasIncomingCall ? 0.65 : 0), lineWidth: 1.2)
                            .padding(.horizontal, 18)
                    )

                    if let studyToast = viewModel.friendStudyToastMessage {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(ThemePalette.charge)
                                .frame(width: 6, height: 6)
                            Text(studyToast)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.foreground)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(palette.raised))
                        .padding(.horizontal, 18)
                        .padding(.top, 4)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    // Layer 2: Body Area (.xbody) with all 10 Tab Transitions
                    bodyArea

                    // Layer 3: Bottom 2-Level Expanding Dock + Pin Button (.xrail)
                    bottomDock
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            if viewModel.isFileDropOverlayVisible {
                dropOverlay
                    .transition(.opacity)
            }

            // Settings › Setup guide › Tour (Batch 5E): floats above whichever page the step opened.
            SetupTourOverlay(viewModel: viewModel, palette: palette)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.easeInOut(duration: 0.16), value: viewModel.isFileDropOverlayVisible)
        .animation(.easeInOut(duration: 0.16), value: viewModel.setupTour)
        .animation(.easeInOut(duration: 0.18), value: viewModel.friendStudyToastMessage)
    }

    // MARK: - Layer 1: Top Bar (.xtop)

    private var topBar: some View {
        HStack(spacing: 8) {
            Text(viewModel.formattedShortDate(viewModel.currentMinuteDate))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.text2)
                .lineLimit(1)

            Spacer(minLength: 8)

            HStack(spacing: 7) {
                if viewModel.isMusicPlaying {
                    Button {
                        withAnimation(TabTransitions.animation(for: viewModel.settings.tabAnim)) {
                            viewModel.selectPage(.media)
                        }
                    } label: {
                        EqualizerView(
                            style: viewModel.settings.eqStyle,
                            color: palette.legibleColor(viewModel.effectiveEqualizerColor),
                            isAnimating: viewModel.isMusicPlaying && viewModel.isExpanded
                        )
                        .padding(.horizontal, 6)
                        .frame(height: 22)
                        .background(Capsule().fill(palette.raised))
                    }
                    .buttonStyle(.plain)
                    .help(nowPlayingTooltip)
                }

                // Lumi `oN`: a bare 16 pt ring (stroke 2.5) while the timer/pomodoro runs, no digits.
                if viewModel.isTimedSessionActive {
                    Button {
                        withAnimation(TabTransitions.animation(for: viewModel.settings.tabAnim)) {
                            viewModel.selectPage(.timer)
                        }
                    } label: {
                        MiniTimerRing(progress: viewModel.timedSessionFraction, accent: palette.legibleColor(palette.accent))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(viewModel.timedSessionStripParts.phase + " · " + viewModel.timedSessionStripParts.remaining)
                }

                Text(viewModel.formattedClock(viewModel.currentMinuteDate))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.foreground)
            }
        }
        .padding(.top, 12)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { _ in
                    let screenPt = NSEvent.mouseLocation
                    if !isDraggingTopBar {
                        isDraggingTopBar = true
                        if let onDragBegan {
                            onDragBegan(screenPt)
                        } else {
                            viewModel.beginPanelDrag(screenPoint: screenPt)
                        }
                    }
                    if let onDragChanged {
                        onDragChanged(screenPt)
                    } else {
                        viewModel.updatePanelDrag(screenPoint: screenPt)
                    }
                }
                .onEnded { _ in
                    let screenPt = NSEvent.mouseLocation
                    if isDraggingTopBar {
                        isDraggingTopBar = false
                        if let onDragEnded {
                            onDragEnded(screenPt)
                        } else {
                            viewModel.endPanelDrag(screenPoint: screenPt)
                        }
                    }
                }
        )
        .contextMenu {
            Button(viewModel.settings.language == .id ? "Reset posisi ke Notch" : "Reset position to Notch") {
                viewModel.resetPositionToNotch()
            }
        }
    }

    /// Lumi: `Now playing: {title} · {artist}`.
    private var nowPlayingTooltip: String {
        guard let track = viewModel.nowPlayingMonitor.state.track else { return "Now playing" }
        let prefix = viewModel.settings.language == .id ? "Sedang diputar" : "Now playing"
        return track.artist.isEmpty ? "\(prefix): \(track.title)" : "\(prefix): \(track.title) · \(track.artist)"
    }

    // MARK: - Layer 2: Body Area (.xbody)

    private var bodyArea: some View {
        let transition = TabTransitions.transition(
            for: viewModel.settings.tabAnim,
            direction: viewModel.navigationDirection
        )
        let usesSolidFadeOverlay: Bool = {
            switch viewModel.settings.theme {
            case .dark, .light, .auto: return true
            case .glass, .gradient: return false
            }
        }()
        let solidSurfaceColor: Color = palette.isLight ? Color(hex: "#f6f6f8") : Color.black

        return ZStack {
            activePageView
                .id(viewModel.selectedPage)
                .transition(transition)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 2)
        .padding(.horizontal, 18)
        .padding(.bottom, 2)
        .overlay(alignment: .bottom) {
            if usesSolidFadeOverlay {
                LinearGradient(
                    colors: [.clear, solidSurfaceColor],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 14)
                .allowsHitTesting(false)
            }
        }
        .clipped()
        .animation(TabTransitions.animation(for: viewModel.settings.tabAnim), value: viewModel.selectedPage)
        .modifier(ElasticSwipeModifier(
            enabled: viewModel.settings.tabAnim == .elastic && viewModel.selectedPage != .weather,
            onSwipeStep: { delta in
                withAnimation(TabTransitions.animation(for: .elastic)) {
                    viewModel.stepVisiblePage(by: delta)
                }
            }
        ))
    }

    @ViewBuilder
    private var activePageView: some View {
        switch viewModel.selectedPage {
        case .today:
            TodayTabView(viewModel: viewModel, palette: palette)
        case .calendar:
            CalendarTabView(viewModel: viewModel, palette: palette)
        case .media:
            MediaLyricsTabView(monitor: viewModel.nowPlayingMonitor, palette: palette, lyricOffset: viewModel.settings.lyricOffset)
        case .weather:
            WeatherTabView(
                monitor: viewModel.weatherMonitor,
                palette: palette,
                fahrenheit: viewModel.settings.fahrenheit,
                language: viewModel.settings.language,
                lumiEnabled: viewModel.settings.lumi,
                lumiLook: viewModel.settings.lumiLook,
                lumiCalm: viewModel.effectiveLumiCalm,
                weatherAlertsEnabled: Binding(
                    get: { viewModel.settings.weatherAlerts },
                    set: { viewModel.settings.weatherAlerts = $0 }
                ),
                onPreviewWeatherAlert: { alert in
                    viewModel.presentProactiveWeatherAlert(alert, isPreview: true)
                }
            )
        case .classes, .deadlines:
            AcademicHubView(viewModel: viewModel, palette: palette)
        case .todo:
            TodoTabView(viewModel: viewModel, palette: palette)
        case .timer:
            FocusTimerTabView(viewModel: viewModel, palette: palette)
        case .study:
            StudyPageView(viewModel: viewModel, palette: palette)
        case .notes:
            NotesTabView(viewModel: viewModel, palette: palette)
        case .clipboard:
            ClipboardTabView(viewModel: viewModel, palette: palette)
        case .deadlist:
            DeadlineListTabView(store: viewModel.deadlineStore, palette: palette)
        case .prompter:
            PrompterTabView(viewModel: viewModel, palette: palette)
        case .friends:
            FriendsPageView(viewModel: viewModel, palette: palette)
        case .groups:
            GroupsPageView(viewModel: viewModel, palette: palette)
        case .ranks:
            RanksPageView(viewModel: viewModel, palette: palette)
        case .profile:
            ProfilePageView(viewModel: viewModel, palette: palette)
        case .shelf:
            FileShelfTabView(store: viewModel.fileShelfStore, palette: palette, soundPlayer: viewModel.soundPlayer, settings: viewModel.settings)
        case .apps:
            PinnedAppsTabView(store: viewModel.pinnedAppsStore, palette: palette, soundPlayer: viewModel.soundPlayer, settings: viewModel.settings)
        case .lumi:
            LumiCustomizationTabView(viewModel: viewModel, palette: palette)
        case .settings:
            SettingsTabView(viewModel: viewModel, palette: palette)
        }
    }

    // MARK: - Header chip row (Lumi `chip`: Shelf → Clear; Clipboard → Pause/Resume + Clear)

    @ViewBuilder
    private var headerChips: some View {
        let isID = viewModel.settings.language == .id
        switch viewModel.selectedPage {
        case .clipboard where !viewModel.isShowingCampusOnboarding:
            HStack(spacing: 6) {
                Spacer()
                headerChip(viewModel.settings.clipPaused ? (isID ? "Lanjutkan" : "Resume") : (isID ? "Jeda" : "Pause"),
                           tint: viewModel.settings.clipPaused ? palette.warnColor : palette.text2) {
                    viewModel.settings.clipPaused.toggle()
                    viewModel.soundPlayer.play(.toggle, settings: viewModel.settings)
                }
                if !viewModel.clipboardStore.entries.isEmpty {
                    headerChip(isID ? "Hapus" : "Clear", tint: palette.text2) {
                        viewModel.clipboardStore.clear()
                        viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
        case .shelf where !viewModel.isShowingCampusOnboarding && !viewModel.fileShelfStore.items.isEmpty:
            HStack(spacing: 6) {
                Spacer()
                headerChip(isID ? "Hapus" : "Clear", tint: palette.text2) {
                    viewModel.soundPlayer.play(.tap, settings: viewModel.settings)
                    viewModel.fileShelfStore.clear()
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 4)
        default:
            EmptyView()
        }
    }

    private func headerChip(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(palette.raised))
    }

    // MARK: - Layer 3: Bottom 2-Level Expanding Dock + Pin Button (.xrail)

    private var bottomDock: some View {
        let visibleGroups = viewModel.settings.visibleGroups
        let activeGroup = viewModel.selectedPage.group

        return HStack(spacing: 6) {
            ScrollViewReader { railProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(visibleGroups) { group in
                        let isGroupActive = (group == activeGroup)
                        let pages = viewModel.settings.visiblePages(in: group)

                        HStack(spacing: 2) {
                            // Group icon button (30x28 pt)
                            Button {
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                                    viewModel.selectGroup(group)
                                }
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    Image(systemName: group.symbolName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(isGroupActive ? palette.foreground : palette.text2)
                                        .frame(width: 30, height: 28)
                                        .background(
                                            Capsule().fill(isGroupActive && pages.count == 1 ? palette.pressed : .clear)
                                        )

                                    if group == .settings, SettingsServices.updateChecker.availableRelease != nil {
                                        // Lumi `rail-dot`: an update is available.
                                        Circle()
                                            .fill(palette.accent)
                                            .frame(width: 6, height: 6)
                                            .offset(x: -3, y: 3)
                                            .accessibilityLabel(viewModel.settings.language == .id ? "Pembaruan tersedia" : "Update available")
                                    }
                                    if group == .campus, viewModel.isCampusExamsFresh {
                                        // Lumi `fresh`: a new SIBANGKU exam schedule is waiting in Campus › Exams.
                                        Circle()
                                            .fill(palette.accent)
                                            .frame(width: 6, height: 6)
                                            .offset(x: -3, y: 3)
                                            .accessibilityLabel(viewModel.settings.language == .id ? "Jadwal ujian baru" : "New exam schedule")
                                    }
                                    if let badge = groupBadgeCount(group), badge > 0, !isGroupActive {
                                        Text(badge > 9 ? "9+" : "\(badge)")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(palette.onAccent)
                                            .padding(.horizontal, 3.5)
                                            .padding(.vertical, 1)
                                            .background(Capsule().fill(palette.accent))
                                            .offset(x: 2, y: -1)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .help(group.title(language: viewModel.settings.language))

                            // Expanding sub-pages for the active group
                            if isGroupActive && pages.count > 1 {
                                HStack(spacing: 2) {
                                    ForEach(pages) { page in
                                        let isSelected = (viewModel.selectedPage == page)
                                        Button {
                                            withAnimation(TabTransitions.animation(for: viewModel.settings.tabAnim)) {
                                                viewModel.selectPage(page)
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Text(page.dockTitle(
                                                    language: viewModel.settings.language,
                                                    campus: viewModel.settings.campusProfile,
                                                    uiFacultyMode: viewModel.settings.uiFacultyMode
                                                ))
                                                .lineLimit(1)
                                                .fixedSize(horizontal: true, vertical: false)
                                                // Lumi `rail-pg-count`.
                                                if let count = pageBadgeCount(page), count > 0 {
                                                    Text(count > 9 ? "9+" : "\(count)")
                                                        .font(.system(size: 8.5, weight: .bold))
                                                        .monospacedDigit()
                                                        .foregroundStyle(isSelected ? palette.foreground : palette.text3)
                                                }
                                            }
                                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                                .foregroundStyle(isSelected ? palette.foreground : palette.text2)
                                                .padding(.horizontal, 8)
                                                .frame(height: 26)
                                                .background {
                                                    if isSelected {
                                                        Capsule()
                                                            .fill(palette.pressed)
                                                            .matchedGeometryEffect(id: "activeSubTab", in: dockNamespace)
                                                    }
                                                }
                                        }
                                        .buttonStyle(.plain)
                                        .id(page)
                                    }
                                }
                                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .leading)))
                            }
                        }
                    }
                }
                .padding(3)
            }
            // Lumi `rail`: vertical wheel → horizontal scroll.
            .background(HorizontalWheelBridge())
            // Lumi keeps the active page in view (`rail` auto-scroll with margin).
            .onAppear { railProxy.scrollTo(viewModel.selectedPage, anchor: .center) }
            .onChange(of: viewModel.selectedPage) { _, page in
                withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                    railProxy.scrollTo(page, anchor: .center)
                }
            }
            }
            .background(Capsule().fill(palette.raised))
            .overlay(Capsule().stroke(palette.rim, lineWidth: palette.isLight ? 0.65 : 0))
            .clipShape(Capsule())
            .frame(height: 34)

            // Right-side Pin Toggle Button (34x34 pt) with trailing-anchored floating toast
            ZStack(alignment: .topTrailing) {
                if let toast = viewModel.pinToastMessage {
                    Text(toast)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.foreground)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(palette.isLight ? Color.white.opacity(0.95) : Color.black.opacity(0.90))
                                .overlay(Capsule().stroke(palette.rim, lineWidth: 0.75))
                        )
                        .fixedSize()
                        .offset(y: -30)
                        .transition(.opacity.combined(with: .offset(y: 4)))
                }

                // Lumi ripple when pinning on: one-shot ring, never a loop.
                Circle()
                    .stroke(palette.accent.opacity(pinRipple ? 0 : 0.55), lineWidth: 2)
                    .frame(width: 34, height: 34)
                    .scaleEffect(pinRipple ? 1.6 : 1)
                    .allowsHitTesting(false)

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.76)) {
                        viewModel.togglePinOpen()
                    }
                    if viewModel.settings.keepOpen {
                        pinRipple = false
                        withAnimation(.easeOut(duration: 0.55)) { pinRipple = true }
                    }
                } label: {
                    let pinned = viewModel.settings.keepOpen
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .font(.system(size: 13, weight: .semibold))
                        .rotationEffect(.degrees(pinned ? 0 : 45))
                        .foregroundStyle(pinned ? palette.onAccent : palette.text2)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle()
                                .fill(pinned ? palette.accent : palette.raised)
                                .overlay(Circle().stroke(palette.rim, lineWidth: (!pinned && palette.isLight) ? 0.65 : 0))
                                .shadow(color: (!palette.isLight && pinned) ? palette.accent.opacity(0.45) : .clear, radius: palette.isLight ? 0 : 8)
                        )
                }
                .buttonStyle(.plain)
                .help(pinHelpText)
                .accessibilityLabel(pinHelpText)
            }
        }
        .padding(.top, 4)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .animation(.spring(response: 0.34, dampingFraction: 0.80), value: viewModel.selectedPage)
        .animation(.easeInOut(duration: 0.2), value: viewModel.pinToastMessage)
    }

    /// Lumi `zL` aria-label / tooltip.
    private var pinHelpText: String {
        let isID = viewModel.settings.language == .id
        if viewModel.settings.keepOpen {
            return isID ? "Lepas sematan: biarkan Island menutup sendiri" : "Unpin: let the island close by itself"
        }
        return isID ? "Biarkan Island tetap terbuka" : "Keep the island open"
    }

    private func pageBadgeCount(_ page: LumiPage) -> Int? {
        switch page {
        case .todo:
            let count = viewModel.todoStore.incompleteCount
            return count > 0 ? count : nil
        case .shelf:
            let count = viewModel.fileShelfStore.items.count
            return count > 0 ? count : nil
        default:
            return nil
        }
    }

    private func groupBadgeCount(_ group: NavGroup) -> Int? {
        switch group {
        case .focus:
            let count = viewModel.todoStore.incompleteCount
            return count > 0 ? count : nil
        case .files:
            let count = viewModel.fileShelfStore.items.count
            return count > 0 ? count : nil
        default:
            return nil
        }
    }

    // MARK: - Finder File Drag-Over Overlay

    private var dropOverlay: some View {
        let label = viewModel.selectedPage == .apps ? "Release to pin" : "Release to add to Shelf"
        return ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(palette.isLight ? Color(hex: "#f6f6f8").opacity(0.96) : Color.black.opacity(0.95))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(
                            palette.foreground.opacity(0.60),
                            style: StrokeStyle(lineWidth: 2, dash: [7, 5])
                        )
                )

            VStack(spacing: 8) {
                Image(systemName: viewModel.selectedPage == .apps ? "square.grid.2x2.fill" : "tray.and.arrow.down.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(palette.legibleColor(palette.accent))
                Text(label)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.foreground)
            }
        }
        .padding(.top, contentTop + 48)
        .padding(.horizontal, 18)
        .padding(.bottom, 64)
    }
}

private struct ElasticSwipeModifier: ViewModifier {
    let enabled: Bool
    let onSwipeStep: (Int) -> Void

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard enabled else { return }
                    let dx = value.translation.width
                    let predicted = value.predictedEndTranslation.width
                    if abs(dx) >= 70 || abs(predicted) >= 140 {
                        onSwipeStep(dx < 0 ? 1 : -1)
                    }
                },
            including: enabled ? .all : .subviews
        )
    }
}
