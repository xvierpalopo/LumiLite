import LumiLiteCore
import SwiftUI

public struct MediaLyricsTabView: View {
    let monitor: NowPlayingMonitor
    let palette: ThemePalette
    let lyricOffset: Double

    public init(monitor: NowPlayingMonitor, palette: ThemePalette, lyricOffset: Double = 0.35) {
        self.monitor = monitor
        self.palette = palette
        self.lyricOffset = lyricOffset
    }

    public var body: some View {
        if let track = monitor.state.track {
            VStack(spacing: 8) {
                trackHeader(track: track)
                progressBar(track: track)
                lyricsSection
            }
        } else {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: "music.note.list")
                    .font(.system(size: 24))
                    .foregroundStyle(palette.text3)
                Text("Nothing Playing")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Text("Play a track on Spotify or Apple Music to see live synced lyrics.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text2)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func trackHeader(track: NowPlayingTrack) -> some View {
        HStack(spacing: 10) {
            artworkView(url: track.artworkURL)
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                    .lineLimit(1)
                Text(track.artist.isEmpty ? track.source.rawValue : track.artist)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.text2)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 10) {
                Button {
                    monitor.previousTrack()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.foreground)
                }
                .buttonStyle(.plain)

                Button {
                    monitor.togglePlayPause()
                } label: {
                    Image(systemName: monitor.state.playbackState == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.onAccent)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(palette.accent))
                }
                .buttonStyle(.plain)

                Button {
                    monitor.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.foreground)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func artworkView(url: URL?) -> some View {
        if let nsImage = monitor.artworkImage {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFill()
        } else if let url {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    artworkPlaceholder
                }
            }
        } else {
            artworkPlaceholder
        }
    }

    private var artworkPlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.raised)
            Image(systemName: "music.note")
                .font(.system(size: 16))
                .foregroundStyle(palette.text2)
        }
    }

    private func progressBar(track: NowPlayingTrack) -> some View {
        let duration = max(track.duration, 1)
        let ratio = min(max(monitor.currentPosition / duration, 0), 1)
        return VStack(spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.raised)
                    Capsule()
                        .fill(palette.legibleAccent)
                        .frame(width: geo.size.width * CGFloat(ratio))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            let fraction = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                            monitor.seek(to: Double(fraction) * duration)
                        }
                )
            }
            .frame(height: 5)

            HStack {
                Text(formatTime(monitor.currentPosition))
                Spacer()
                Text(formatTime(track.duration))
            }
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(palette.text3)
        }
    }

    @ViewBuilder
    private var lyricsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch monitor.lyricsState {
            case .idle:
                Text("Waiting for track...")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .loading:
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Fetching synced lyrics from LRCLIB...")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .unavailable:
                Text("Synced lyrics unavailable for this track.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.text3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .loaded(let result):
                if result.hasSyncedLyrics {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 7) {
                                ForEach(result.syncedLines) { line in
                                    let isActive = monitor.activeLyricIndex == line.id
                                    Button {
                                        monitor.seek(to: max(0, line.time - lyricOffset))
                                    } label: {
                                        Text(line.text.isEmpty ? "♪" : line.text)
                                            .font(.system(size: isActive ? 16.5 : 12.5, weight: isActive ? .bold : .medium))
                                            .foregroundStyle(isActive ? palette.foreground : palette.text3)
                                            .shadow(color: (!palette.isLight && isActive) ? palette.accent.opacity(0.30) : .clear, radius: palette.isLight ? 0 : 6)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.vertical, isActive ? 2 : 0)
                                            .animation(.easeOut(duration: 0.22), value: isActive)
                                    }
                                    .buttonStyle(.plain)
                                    .id(line.id)
                                }
                            }
                            .padding(.vertical, 12)
                        }
                        .onAppear {
                            if let active = monitor.activeLyricIndex {
                                proxy.scrollTo(active, anchor: .center)
                            }
                        }
                        .onChange(of: monitor.activeLyricIndex) { _, newIndex in
                            guard let newIndex else {
                                // Seek back to intro (before first lyric timestamp): scroll to top.
                                if let firstID = result.syncedLines.first?.id {
                                    proxy.scrollTo(firstID, anchor: .top)
                                }
                                return
                            }
                            // Seeks / Back jumps scroll instantly; only natural advances animate.
                            if monitor.lastLyricChange == .advanced {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                    proxy.scrollTo(newIndex, anchor: .center)
                                }
                            } else {
                                proxy.scrollTo(newIndex, anchor: .center)
                            }
                        }
                    }
                    // Two tracks share line ids 0...n: a per-track identity avoids stale scroll state.
                    .id(monitor.state.track?.identityKey ?? "none")
                } else if let plain = result.plainLyrics, !plain.isEmpty {
                    ScrollView(.vertical, showsIndicators: false) {
                        Text(plain)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text("No lyrics text returned.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.text3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.raised)
        )
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}
