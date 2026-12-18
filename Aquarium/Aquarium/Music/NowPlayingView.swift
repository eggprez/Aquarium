//  What is playing: the bar above the tab bar, and the screen it opens.
//
//  The bar is the one piece of the music player that is on every screen of
//  the app, so it is small and says three things — the cover, the song, and
//  whether it is playing — with Play/Pause and Next under a thumb. The screen
//  behind it is the whole instrument: where the music is coming from across
//  the top, the cover big, a scrubber, one row of transport with shuffle and
//  repeat at its ends and Play in the accent at its middle, volume, and a
//  foot of lyrics, AirPlay, the sleep timer and the queue. The queue is a
//  card that comes up over all of it, leaving the top in view, and goes back
//  down with a swipe — the player under it doesn't move.

import AVKit
import MediaPlayer
import SwiftUI

#if os(iOS) || os(macOS)

// MARK: - Mini player

/// The line along the bottom of the mini player.
///
/// Its own view so that it is the only thing reading the position, which
/// changes twice a second: read in the bar's body, it redrew the whole bar —
/// the material, the artwork, the shadows — on every screen of the app for as
/// long as anything played. Scaled rather than measured, which draws the
/// same line without a geometry pass.
private struct MiniPlayerProgress: View {
    @Environment(MusicPlayer.self) private var music

    var body: some View {
        if music.duration > 0 {
            Rectangle().fill(Theme.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 2)
                .scaleEffect(x: min(1, max(0, music.position / music.duration)), y: 1, anchor: .leading)
                .testAnchor(TestID.MiniPlayer.progress)
        }
    }
}

struct MiniPlayerBar: View {
    @Environment(MusicPlayer.self) private var music
    @State private var presenter = NowPlayingPresentation.shared

    var body: some View {
        if music.isActive, let song = music.current {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    MusicArtwork(item: song, width: 200, radius: 6, placeholderSymbol: song.isAudiobook ? "book" : "music.note")
                        .frame(width: 44, height: 44)
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                        .testAnchor(TestID.MiniPlayer.artwork)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(song.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .foregroundStyle(Theme.text)
                            .accessibilityIdentifier(TestID.MiniPlayer.title)
                        Text(secondLine(song))
                            .font(.caption)
                            .lineLimit(1)
                            .foregroundStyle(Theme.textDim)
                            .accessibilityIdentifier(TestID.MiniPlayer.subtitle)
                    }
                    Spacer(minLength: 8)
                    Button { music.togglePlayPause() } label: {
                        Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.title2)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier(TestID.MiniPlayer.playPause)
                    Button {
                        if song.isAudiobook { music.seek(by: 30) } else { music.skipNext() }
                    } label: {
                        Image(systemName: song.isAudiobook ? "goforward.30" : "forward.end.fill")
                            .font(.title3)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    // The symbol's own name is "Go To Start", which is the
                    // opposite of what the button does.
                    .accessibilityLabel(song.isAudiobook ? "Skip forward 30 seconds" : "Next")
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.text)
                    .disabled(!song.isAudiobook && !music.hasNext)
                    .accessibilityIdentifier(TestID.MiniPlayer.next)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .background(Theme.raised.opacity(0.85))
                .overlay(alignment: .bottom) { MiniPlayerProgress() }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border.opacity(0.7), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .contentShape(Rectangle())
                .onTapGesture { presenter.isPresented = true }
                .gesture(
                    DragGesture(minimumDistance: 20).onEnded { value in
                        if value.translation.height < -30 { presenter.isPresented = true }
                    }
                )
                .testAnchor(TestID.MiniPlayer.expand)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .animation(.easeOut(duration: 0.2), value: music.isActive)
            .testAnchor(TestID.MiniPlayer.root)
        }
    }

    private func secondLine(_ song: BaseItem) -> String {
        if song.isAudiobook, let chapter = music.currentChapter?.Name, !chapter.isEmpty { return chapter }
        let artist = song.artistLine
        return artist.isEmpty ? (song.Album ?? "") : artist
    }
}

// MARK: - Now Playing

struct NowPlayingView: View {
    @Environment(MusicPlayer.self) private var music
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    #if os(iOS)
    @Environment(\.devicePose) private var pose
    #endif

    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showLeanings = false
    @State private var isMixing = false
    @State private var scrubbing: Double?

    /// What sits where the cover normally is.
    private enum Panel { case art, lyrics }
    private var panel: Panel { showLyrics ? .lyrics : .art }

    var body: some View {
        ZStack {
            background
            if let song = music.current {
                Group {
                    #if os(iOS)
                    // Half-folded on a table: the cover, or the lyrics, stand
                    // up on the top half and the controls lie flat on the
                    // bottom — see `DevicePose`.
                    if pose == .halfFolded {
                        FoldSplit(split: true) {
                            VStack(spacing: 0) {
                                upperColumn(song)
                            }
                            .padding(.horizontal, 24)
                            .padding(.top, 18)
                            .padding(.bottom, 12)
                            .frame(maxWidth: columnWidth)
                        } lower: {
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                lowerColumn(song)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 24)
                            .frame(maxWidth: columnWidth)
                        }
                    } else {
                        column(song)
                    }
                    #else
                    column(song)
                    #endif
                }
                .animation(.easeInOut(duration: 0.25), value: showLyrics)
                // The player is still there under the card, just out of reach.
                .accessibilityHidden(showQueue)
            }
            if showQueue {
                // The strip of player left showing: a tap on it puts the card
                // away, as a tap above a sheet does.
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { setQueue(false) }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                QueueCard { setQueue(false) }
                    .frame(maxWidth: columnWidth.map { $0 + 80 })
                    .padding(.top, Self.queueCardTop)
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            }
        }
        // Dragging the card down is the card's, not the whole screen's.
        .interactiveDismissDisabled(showQueue)
        .preferredColorScheme(.dark)
        .modifier(SongInfoHost(overNowPlaying: true))
        .sheet(isPresented: $showLeanings) {
            if let station = music.station {
                StationLeaningsSheet(station: station)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .preferredColorScheme(.dark)
            }
        }
        .testAnchor(TestID.NowPlaying.root)
    }

    /// The whole screen as one column: the cover above, the controls below.
    private func column(_ song: BaseItem) -> some View {
        VStack(spacing: 0) {
            upperColumn(song)
            lowerColumn(song)
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .frame(maxWidth: columnWidth)
    }

    /// The top bar and the cover — or the lyrics in its place.
    @ViewBuilder
    private func upperColumn(_ song: BaseItem) -> some View {
        topBar(song)
            .padding(.bottom, 8)
        switch panel {
        case .lyrics:
            LyricsView()
                .transition(.opacity)
        case .art:
            Spacer(minLength: 12)
            artwork(song)
            Spacer(minLength: 16)
        }
    }

    /// Everything under the cover: what is playing, and the controls.
    @ViewBuilder
    private func lowerColumn(_ song: BaseItem) -> some View {
        titleBlock(song)
            .padding(.top, panel == .art ? 0 : 6)
        scrubber
            .padding(.top, 14)
        transport(song)
            .padding(.top, 10)
        volume
            .padding(.top, 16)
        bottomBar(song)
            .padding(.top, 14)
            .padding(.bottom, 20)
    }

    /// Where the queue card's top edge sits: just under the top bar, so where
    /// this is playing from stays in view above it.
    private static let queueCardTop: CGFloat = 62

    /// How wide the player may grow, or nil for the whole width.
    ///
    /// On an iPad this is a full-screen cover (see `NowPlayingPresenter`),
    /// and the phone's layout stretched across it put a cover nine hundred
    /// points wide over a scrubber and a row of transport spread from edge to
    /// edge. Held to a column instead, the way the rest of the app holds its
    /// cards and forms to a readable width, the cover is sized by the column
    /// — or by the height that is left, in landscape — and the controls stay
    /// within a thumb's reach of each other. The room's colour still fills
    /// the screen behind it. Split View's compact width is the phone layout.
    private var columnWidth: CGFloat? { sizeClass == .regular ? 600 : nil }

    private func setQueue(_ shown: Bool) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { showQueue = shown }
    }

    /// The cover, blurred to nothing and darkened: the colour of the record
    /// as the colour of the room.
    private var background: some View {
        ZStack {
            Theme.background
            if let song = music.current {
                RemoteImage(url: MusicArt.url(song, width: 200), blurHash: MusicArt.hash(song))
                    .blur(radius: 60)
                    .scaleEffect(1.4)
                    .opacity(0.55)
            }
            // Down into the app's own near-black rather than plain black, so
            // the foot of the screen is the same room as every other page.
            LinearGradient(
                colors: [.black.opacity(0.2), Color(hex: 0x0E0E14).opacity(0.88)],
                startPoint: .top, endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    /// Where this is playing from, with the way out at one end and the menu
    /// at the other.
    private func topBar(_ song: BaseItem) -> some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier(TestID.NowPlaying.close)
            VStack(spacing: 1) {
                Text(song.isAudiobook ? "Listening to" : "Playing from")
                    .font(.caption2.weight(.bold))
                    .textCase(.uppercase)
                    .tracking(1.1)
                    .foregroundStyle(.white.opacity(0.55))
                Text(music.queueTitle ?? song.Album ?? "Your Library")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(0.9))
                    .accessibilityIdentifier(TestID.NowPlaying.source)
                // Said for as long as the offline mix is what's queued — back
                // online included: it only changes when Instant Mix is
                // pressed again.
                if music.mixIsOfflineFallback {
                    Label("Offline — mixed from your downloads", systemImage: "wifi.slash")
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(Theme.link)
                        .padding(.top, 1)
                        .accessibilityIdentifier(TestID.NowPlaying.offlineMix)
                }
            }
            .frame(maxWidth: .infinity)
            Menu {
                MusicItemMenu(item: song)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityIdentifier(TestID.NowPlaying.more)
        }
    }

    private func artwork(_ song: BaseItem) -> some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            MusicArtwork(item: song, width: 1000, radius: 12, placeholderSymbol: song.isAudiobook ? "book" : "music.note")
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                // Paused, the cover fades back a little rather than moving.
                .saturation(music.isPlaying ? 1 : 0.55)
                .opacity(music.isPlaying ? 1 : 0.8)
                .animation(.easeInOut(duration: 0.3), value: music.isPlaying)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .testAnchor(TestID.NowPlaying.artwork)
    }

    private func titleBlock(_ song: BaseItem) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                // Two lines before it truncates. The three buttons beside it
                // take nearly half the row, and on one line most titles with
                // more than three words in them ended in an ellipsis — "I Hate
                // Myself fo…" — on every phone, the largest included. The
                // artwork above gives up the height; it is sized to what is
                // left.
                Text(song.title)
                    .font(.title2.weight(.bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.white)
                    .accessibilityIdentifier(TestID.NowPlaying.title)
                Button {
                    goToArtist(song)
                } label: {
                    Text(subtitle(song))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .disabled(song.isAudiobook)
                .accessibilityIdentifier(TestID.NowPlaying.artist)
            }
            Spacer()
            Button {
                Task { await toggleFavorite(song) }
            } label: {
                Image(systemName: song.userData.isFavorite ? "star.fill" : "star")
                    .font(.title3)
                    .foregroundStyle(song.userData.isFavorite ? Theme.accent : .white.opacity(0.8))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(TestID.NowPlaying.favorite)
        }
    }

    @ViewBuilder
    private var sleepOptions: some View {
        if music.sleepDeadline != nil {
            Section(sleepLabel) {
                Button("Turn off", role: .destructive) { music.cancelSleepTimer() }
                    .accessibilityIdentifier(TestID.NowPlaying.sleepOff)
            }
        }
        ForEach([15, 30, 45, 60, 90], id: \.self) { minutes in
            Button("\(minutes) minutes") { music.setSleepTimer(minutes: minutes) }
                .accessibilityIdentifier(TestID.NowPlaying.sleepOption(minutes))
        }
    }

    private var sleepLabel: String {
        guard let deadline = music.sleepDeadline else { return "Sleep Timer" }
        let minutes = max(1, Int(deadline.timeIntervalSinceNow / 60))
        return "Sleep in \(minutes) min"
    }

    private var speedMenu: some View {
        Menu {
            ForEach(MusicPlayer.speeds, id: \.self) { rate in
                Button {
                    music.speed = rate
                } label: {
                    if abs(music.speed - rate) < 0.001 {
                        Label(PlayerModel.speedName(rate), systemImage: "checkmark")
                    } else {
                        Text(PlayerModel.speedName(rate))
                    }
                }
                .accessibilityIdentifier(TestID.NowPlaying.speedOption("\(rate)"))
            }
        } label: {
            Text(abs(music.speed - 1) < 0.001 ? "1×" : PlayerModel.speedName(music.speed))
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(abs(music.speed - 1) < 0.001 ? .white.opacity(0.7) : Theme.link)
                .frame(width: 44, height: 40)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Speed")
        .accessibilityIdentifier(TestID.NowPlaying.speed)
    }

    private var scrubber: some View {
        VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { scrubbing ?? music.position },
                    set: { scrubbing = $0 }
                ),
                in: 0...max(1, music.duration),
                onEditingChanged: { editing in
                    if !editing, let target = scrubbing {
                        music.seek(to: target)
                        scrubbing = nil
                    }
                }
            )
            .tint(.white.opacity(0.9))
            .accessibilityIdentifier(TestID.NowPlaying.scrubber)
            HStack {
                Text(Format.clock(scrubbing ?? music.position))
                    .accessibilityIdentifier(TestID.NowPlaying.elapsed)
                Spacer()
                if let chapter = music.currentChapter?.Name, music.current?.isAudiobook == true {
                    Text(chapter).lineLimit(1)
                        .accessibilityIdentifier(TestID.NowPlaying.chapter)
                    Spacer()
                }
                Text("-" + Format.clock(max(0, music.duration - (scrubbing ?? music.position))))
                    .accessibilityIdentifier(TestID.NowPlaying.remaining)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
        }
    }

    private func transport(_ song: BaseItem) -> some View {
        HStack(spacing: 0) {
            // A book has no order to shuffle; its speed goes where shuffle is.
            if song.isAudiobook {
                speedMenu
            } else {
                toggle("shuffle", isOn: music.isShuffled, label: "Shuffle") { music.toggleShuffle() }
                    .accessibilityIdentifier(TestID.NowPlaying.shuffle)
            }
            Spacer(minLength: 0)
            Button {
                // The glyph says fifteen seconds, so it is fifteen seconds;
                // chapters are skipped from the foot of the screen.
                if song.isAudiobook { music.seek(by: -15) } else { music.skipPrevious() }
            } label: {
                Image(systemName: song.isAudiobook ? "gobackward.15" : "backward.end.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 60, height: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityIdentifier(TestID.NowPlaying.previous)
            Spacer(minLength: 0)
            Button { music.togglePlayPause() } label: {
                ZStack {
                    Circle().fill(Theme.accentStrong)
                    if music.isBuffering, !music.isPlaying {
                        ProgressView().tint(.white).scaleEffect(1.2)
                    } else {
                        Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.system(size: 30, weight: .bold))
                    }
                }
                .frame(width: 74, height: 74)
                .shadow(color: Theme.accentStrong.opacity(0.45), radius: 16, y: 6)
                .contentShape(Circle())
            }
            .buttonStyle(PosterButtonStyle())
            .foregroundStyle(.white)
            .accessibilityLabel(music.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier(TestID.NowPlaying.playPause)
            Spacer(minLength: 0)
            Button {
                if song.isAudiobook { music.seek(by: 30) } else { music.skipNext() }
            } label: {
                Image(systemName: song.isAudiobook ? "goforward.30" : "forward.end.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 60, height: 64)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(song.isAudiobook ? "Skip forward 30 seconds" : "Next")
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .disabled(!song.isAudiobook && !music.hasNext)
            .opacity(!song.isAudiobook && !music.hasNext ? 0.4 : 1)
            .accessibilityIdentifier(TestID.NowPlaying.next)
            Spacer(minLength: 0)
            toggle(
                music.repeatMode == .one ? "repeat.1" : "repeat",
                isOn: music.repeatMode != .off, label: "Repeat"
            ) { music.repeatMode = music.repeatMode.next }
            .accessibilityIdentifier(TestID.NowPlaying.repeatMode)
        }
    }

    /// One of the small switches around the transport and along the foot:
    /// lit in the accent, on a faint pill, while it is on.
    private func toggle(_ symbol: String, isOn: Bool, dimmed: Bool = false, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(isOn ? Theme.link : .white.opacity(dimmed ? 0.35 : 0.7))
                .frame(width: 44, height: 40)
                .background(isOn ? .white.opacity(0.14) : .clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var volume: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.caption)
            SystemVolumeSlider()
                .frame(height: 24)
            Image(systemName: "speaker.wave.3.fill").font(.caption)
        }
        .foregroundStyle(.white.opacity(0.6))
        .testAnchor(TestID.NowPlaying.volume)
    }

    private func bottomBar(_ song: BaseItem) -> some View {
        // A book has no lyrics and no queue behind it; with chapters, the two
        // ends of the foot step through them instead.
        let stepsChapters = song.isAudiobook && !music.chapters.isEmpty
        return HStack {
            if stepsChapters {
                toggle("backward.end", isOn: false, label: "Previous Chapter") { music.skipChapter(-1) }
                    .accessibilityIdentifier(TestID.NowPlaying.previousChapter)
            } else {
                toggle("text.quote", isOn: showLyrics, dimmed: song.HasLyrics == false, label: "Lyrics") {
                    withAnimation { showLyrics.toggle() }
                }
                .disabled(song.isAudiobook)
                .opacity(song.isAudiobook ? 0.3 : 1)
                .accessibilityIdentifier(TestID.NowPlaying.lyrics)
            }
            // A mix like this song, after it, in place of what was coming.
            if song.isSong {
                Spacer()
                instantMixButton(song)
            }
            // A station only: what it has come to lean toward, by points —
            // the artists and genres what was played out and skipped has
            // put ahead.
            if music.station != nil, song.isSong {
                Spacer()
                toggle("chart.bar.xaxis", isOn: showLeanings, label: "What's leading in the mix") {
                    showLeanings = true
                }
                .accessibilityIdentifier(TestID.NowPlaying.leanings)
            }
            Spacer()
            AirPlayButton()
                .frame(width: 44, height: 40)
                .testAnchor(TestID.NowPlaying.airPlay)
            Spacer()
            Menu {
                sleepOptions
            } label: {
                Image(systemName: music.sleepDeadline != nil ? "moon.zzz.fill" : "moon.zzz")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(music.sleepDeadline != nil ? Theme.link : .white.opacity(0.7))
                    .frame(width: 44, height: 40)
                    .background(music.sleepDeadline != nil ? .white.opacity(0.14) : .clear, in: Capsule())
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(sleepLabel)
            .accessibilityIdentifier(TestID.NowPlaying.sleepTimer)
            Spacer()
            if stepsChapters {
                toggle("forward.end", isOn: false, label: "Next Chapter") { music.skipChapter(1) }
                    .accessibilityIdentifier(TestID.NowPlaying.nextChapter)
            } else {
                toggle("list.bullet", isOn: showQueue, label: "Queue") { setQueue(!showQueue) }
                    .accessibilityIdentifier(TestID.NowPlaying.queue)
            }
        }
    }

    private func instantMixButton(_ song: BaseItem) -> some View {
        Button {
            Task { await instantMix(from: song) }
        } label: {
            Group {
                if isMixing {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "wand.and.stars")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: 44, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isMixing)
        .accessibilityLabel("Instant Mix")
        .accessibilityIdentifier(TestID.NowPlaying.instantMix)
    }

    /// Instant Mix: this song keeps playing, and a mix of it replaces Up
    /// Next — the server's or Aquarium's, as Settings says. Offline it can
    /// only be Aquarium's, from downloads, and that is said here and at the
    /// top of the player.
    private func instantMix(from song: BaseItem) async {
        isMixing = true
        defer { isMixing = false }
        let result = await MusicMixes.instantMix(from: song)
        guard result.started else {
            return app.toast(
                result.isLocal ? "Nothing on this device to mix with this song" : "Couldn't build a mix from this song",
                tone: .error
            )
        }
        if music.mixIsOfflineFallback {
            app.toast("Offline — Instant Mix is Aquarium's, from your downloads", tone: .info)
        } else {
            app.toast("Instant Mix is up next", tone: .ok)
        }
    }

    private func subtitle(_ song: BaseItem) -> String {
        if song.isAudiobook { return song.AlbumArtist ?? song.artistLine }
        let artist = song.artistLine
        // The album is left out when the top of the screen already says it.
        if let album = song.Album, !album.isEmpty, !artist.isEmpty, album != music.queueTitle {
            return "\(artist) — \(album)"
        }
        return artist.isEmpty ? (song.Album ?? "") : artist
    }

    private func goToArtist(_ song: BaseItem) {
        guard let id = (song.ArtistItems?.first ?? song.AlbumArtists?.first)?.Id else { return }
        dismiss()
        app.show(.music)
        app.push(.music(.artist(id)))
    }

    private func toggleFavorite(_ song: BaseItem) async {
        let next = !MusicFavoriteMarks.shared.isFavorite(song)
        do {
            // Kept on this device and sent later when there is no server.
            _ = try await MusicFavorites.set(song, favorite: next)
            MusicFavoriteMarks.shared.set(song.Id, next)
            music.markFavorite(song.Id, next)
            ItemMutations.shared.changed()
        } catch {
            app.toast("Couldn't update favorites", tone: .error)
        }
    }
}

// MARK: - What's leading

/// The station's standings: the genres and artists that are ahead on
/// points right now, and the ones falling behind, read off
/// `StationSession`. Every finished song and skip moves them, and
/// the last few move them most, so this is the mix's mood at this moment
/// rather than a record of taste.
private struct StationLeaningsSheet: View {
    let station: LiveStation

    private var session: StationSession { station.session }

    var body: some View {
        NavigationStack {
            List {
                if session.reactions == 0 {
                    Section {
                        Text("Nothing is ahead yet. Let a few songs play out and skip the ones that don't fit, and the mix starts to lean.")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier(TestID.Stations.leaningsEmpty)
                    }
                } else {
                    standings("Genres", session.genreLeanings.map { Leaning(name: MusicNames.genreName($0.name), points: $0.points) })
                    standings("Artists", session.artistLeanings.map { Leaning(name: MusicNames.artistName($0.name), points: $0.points) })
                }
            }
            .navigationTitle("What's leading")
            #if os(iOS)
            .inlineNavigationTitle()
            #endif
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("What's leading").font(.headline)
                        Text(station.title).font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier(TestID.Stations.leaningsStation)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("After \(session.reactions) reaction\(session.reactions == 1 ? "" : "s") in this station. The newest count most, and it all resets when the station ends.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier(TestID.Stations.leaningsFootnote)
            }
        }
        .testAnchor(TestID.Stations.leanings)
    }

    private struct Leaning: Identifiable {
        let name: String
        let points: Double
        var id: String { name }
    }

    /// Ahead first, then whatever has slipped below zero — a skipped artist,
    /// a genre skipped a few times — so the card says what the mix is steering away
    /// from as well as toward.
    @ViewBuilder
    private func standings(_ title: String, _ all: [Leaning]) -> some View {
        let scale = all.map { abs($0.points) }.max() ?? 1
        let ahead = all.filter { $0.points > 0.05 }.prefix(8)
        let behind = all.filter { $0.points < -0.05 }.suffix(5).reversed()
        if !ahead.isEmpty {
            Section(title) {
                ForEach(Array(ahead)) { row($0, scale: scale) }
            }
        }
        if !behind.isEmpty {
            Section("\(title) losing ground") {
                ForEach(Array(behind)) { row($0, scale: scale) }
            }
        }
    }

    private func row(_ leaning: Leaning, scale: Double) -> some View {
        let fraction = max(0.04, min(1, abs(leaning.points) / max(scale, 0.01)))
        let positive = leaning.points > 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(leaning.name)
                    .lineLimit(1)
                Spacer()
                Text(Self.points(leaning.points))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(positive ? Theme.link : .secondary)
            }
            GeometryReader { geo in
                Capsule()
                    .fill(positive ? Theme.link : Color.secondary.opacity(0.5))
                    .frame(width: geo.size.width * fraction)
            }
            .frame(height: 5)
            .background(Capsule().fill(.white.opacity(0.08)))
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(TestID.Stations.leaningRow(TestID.key(leaning.name)))
    }

    private static func points(_ value: Double) -> String {
        let sign = value < 0 ? "−" : "+"
        return sign + String(format: "%.1f", abs(value))
    }
}

// MARK: - Queue

/// Up Next as a card over the player. It follows a finger dragged down on
/// its top — the grabber and the heading, not the list, whose rows drag to
/// reorder — and goes away past a third of the way or on a flick.
private struct QueueCard: View {
    var close: () -> Void
    @State private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    Capsule()
                        .fill(.white.opacity(0.35))
                        .frame(width: 36, height: 5)
                        .padding(.top, 8)
                        .padding(.bottom, 10)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: close)
                        .accessibilityLabel("Close Up Next")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier(TestID.NowPlaying.queueClose)
                    QueueHeader()
                        .padding(.horizontal, 20)
                        .padding(.bottom, 8)
                }
                .contentShape(Rectangle())
                .gesture(grip(height: geo.size.height))
                QueueList()
                    .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background {
                let shape = UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous)
                shape.fill(Color(hex: 0x16161E).opacity(0.94))
                    .background(.ultraThinMaterial, in: shape)
                    .overlay(shape.stroke(.white.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.4), radius: 20, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            }
            .offset(y: drag)
        }
        .testAnchor(TestID.NowPlaying.queueRoot)
        .accessibilityAction(.escape, close)
    }

    private func grip(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                // Up past where it rests, it gives a little and no more.
                let y = value.translation.height
                drag = y > 0 ? y : y / 6
            }
            .onEnded { value in
                if value.translation.height > height / 3 || value.predictedEndTranslation.height > height / 2 {
                    close()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { drag = 0 }
                }
            }
    }
}

/// What Up Next is playing from, and the way to empty it.
private struct QueueHeader: View {
    @Environment(MusicPlayer.self) private var music

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Up Next")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .accessibilityIdentifier(TestID.NowPlaying.queueTitle)
                if let title = music.queueTitle {
                    Text("From \(title)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .accessibilityIdentifier(TestID.NowPlaying.queueSource)
                }
                if music.station != nil, !music.isShuffled {
                    Label("Changes with what you play, skip and rate", systemImage: "sparkles")
                        .font(.caption2)
                        .foregroundStyle(Theme.link)
                        .accessibilityIdentifier(TestID.NowPlaying.queueStationNote)
                }
            }
            Spacer()
            if music.hasUpNext {
                Button("Clear") { music.clearUpNext() }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(TestID.NowPlaying.queueClear)
            }
        }
    }
}

/// The songs still to come: tap one to go to it, drag to reorder, swipe
/// to take one out.
private struct QueueList: View {
    @Environment(MusicPlayer.self) private var music

    var body: some View {
        if !music.hasUpNext {
            VStack(spacing: 6) {
                Image(systemName: "music.note.list").font(.title).foregroundStyle(.white.opacity(0.4))
                Text(music.repeatMode == .all ? "The queue starts over from the top." : "Nothing queued after this.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .testAnchor(TestID.NowPlaying.queueEmpty)
        } else {
            List {
                ForEach(music.upNext) { entry in
                    HStack(spacing: 12) {
                        MusicArtwork(item: entry.item, width: 160, radius: 5)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.item.title).font(.subheadline).lineLimit(1).foregroundStyle(.white)
                            Text(entry.item.artistLine).font(.caption).lineLimit(1).foregroundStyle(.white.opacity(0.6))
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { music.skip(to: entry) }
                    .testAnchor(TestID.NowPlaying.queueRow(entry.item.Id))
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(.white.opacity(0.1))
                    // Room on the left for the delete control the list
                    // shows while it is editable: at zero it sits against
                    // the cover.
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 0))
                }
                .onDelete { offsets in
                    // One copy of the list, taken before anything is
                    // removed — not a fresh copy per row deleted.
                    let listed = music.upNext
                    for i in offsets.sorted(by: >) where listed.indices.contains(i) {
                        music.remove(listed[i])
                    }
                }
                .onMove { from, to in music.moveUpNext(fromOffsets: from, toOffset: to) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
            .testAnchor(TestID.NowPlaying.queueList)
        }
    }
}

// MARK: - System controls

#if os(iOS)
/// The system's own volume slider, which is the only one that moves the
/// device's volume. Drawn without its route button — that is the AirPlay
/// button in the row below.
struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView()
        view.showsVolumeSlider = true
        view.tintColor = UIColor.white.withAlphaComponent(0.85)
        return view
    }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor.white.withAlphaComponent(0.7)
        view.activeTintColor = UIColor(Theme.accent)
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
#elseif os(macOS)
/// A Mac has no system volume slider to borrow: this is the music player's
/// own volume, as Music's slider is — the Mac's volume stays the keyboard's.
struct SystemVolumeSlider: View {
    @Environment(MusicPlayer.self) private var music
    @State private var level: Float = 1

    var body: some View {
        Slider(value: $level, in: 0...1)
            .controlSize(.small)
            .tint(.white.opacity(0.85))
            .accessibilityLabel("Volume")
            .onAppear { level = music.player.volume }
            .onChange(of: level) { _, new in music.player.volume = new }
    }
}

/// The route picker for the music player: AirPlay speakers, a HomePod.
struct AirPlayButton: NSViewRepresentable {
    @Environment(MusicPlayer.self) private var music

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.player = music.player
        view.isRoutePickerButtonBordered = false
        return view
    }
    func updateNSView(_ view: AVRoutePickerView, context: Context) {
        view.player = music.player
    }
}
#endif

#endif
