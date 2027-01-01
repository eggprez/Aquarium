//  The moment overlays and the badges: things drawn over the picture that
//  come and go with their moment rather than with the controls. Skip intro /
//  Skip credits, the Up Next card, the bitrate notice, the error card, the banner for a stream with no picture, the ripple a
//  double-tap leaves, the 2× badge and the edge-drag level.
//
//  Shared by every platform's chrome. The Mac keeps its Title Case and
//  tighter corners here, by `#if`. On a television the prompts answer to a
//  click rather than a tap, so the Up Next card says so instead of carrying
//  buttons the remote could never reach while `RemoteInput` holds focus, and
//  the skip pill is drawn as the focused thing it stands for.

import SwiftUI

// MARK: - Styling

extension View {
    /// What the overlays sit on: the black wash the phone's and the
    /// television's controls use.
    func overlayBackdrop<S: InsettableShape>(_ shape: S, opacity: Double) -> some View {
        background(.black.opacity(opacity), in: shape)
    }

    /// The overlays read as part of the dark HUD whatever the app's theme.
    func playerOverlayScheme() -> some View {
        environment(\.colorScheme, .dark)
    }

    /// Return and Escape, on the platforms with a keyboard to press them on.
    @ViewBuilder
    func playerDefaultAction() -> some View {
        #if os(macOS)
        keyboardShortcut(.defaultAction)
        #else
        self
        #endif
    }

    @ViewBuilder
    func playerCancelAction() -> some View {
        #if os(macOS)
        keyboardShortcut(.cancelAction)
        #else
        self
        #endif
    }
}

// MARK: - Error


struct PlayerErrorCard: View {
    @Environment(PlayerModel.self) private var player
    let message: String

    private enum Choice { case retry, smaller, close }
    /// Taken on appearing on a television: focus was with `RemoteInput`,
    /// which lets go of it when the card comes up but can't say where it
    /// should go.
    @FocusState private var focused: Choice?

    var body: some View {
        card
            #if os(tvOS)
            .focusSection()
            .onAppear { focused = player.canRetry ? .retry : player.item != nil && player.canTrySmallerStream ? .smaller : .close }
            .onExitCommand { player.stop(reason: "error card") }
            #endif
    }

    private var card: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34))
                .foregroundStyle(Theme.warn)
            Text("This didn't play")
                .font(.headline)
                .foregroundStyle(.white)
            // What the stream turned out to contain, when it could be read,
            // in place of AVFoundation's own message — see `StreamDiagnosis`.
            Text(player.noVideoDetail ?? message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: PlayerMetrics.television ? 900 : 420)
                .accessibilityIdentifier(TestID.Player.errorMessage)
            HStack(spacing: 12) {
                if player.canRetry {
                    Button(PlayerOverlayText.label(mac: "Try Again", elsewhere: "Try again")) {
                        Task { await player.retry() }
                    }
                    .appButtonStyle(prominent: true)
                    .playerDefaultAction()
                    .focused($focused, equals: .retry)
                    .accessibilityIdentifier(TestID.Player.errorRetry)
                }
                // Only for a stream the server is choosing a bitrate for.
                // A smaller stream is the server converting video: the button
                // stays, greyed out under the words, while it won't.
                if player.item != nil {
                    Button {
                        Task { await player.changeQuality(to: Quality.smallerStream(than: player.currentBitrate)) }
                    } label: {
                        let title = PlayerOverlayText.label(mac: "Try a Smaller Stream", elsewhere: "Try a smaller stream")
                        if player.canTrySmallerStream { Text(title) } else { TranscodeUnavailableLabel(title: title) }
                    }
                    .disabled(!player.canTrySmallerStream)
                    .appButtonStyle(prominent: !player.canRetry && player.canTrySmallerStream)
                    .focused($focused, equals: .smaller)
                    .accessibilityIdentifier(TestID.Player.errorSmallerStream)
                }
                Button("Close") { player.stop(reason: "error card closed") }
                    .appButtonStyle()
                    .playerCancelAction()
                    .focused($focused, equals: .close)
                    .accessibilityIdentifier(TestID.Player.errorClose)
            }
        }
        .padding(PlayerMetrics.television ? 60 : 28)
        // Fully opaque, unlike the other cards: it sits where the play glyph
        // is, and at a lesser opacity the glyph showed through as a ghost.
        .overlayBackdrop(RoundedRectangle(cornerRadius: PlayerOverlayText.corner, style: .continuous), opacity: 1)
        .playerOverlayScheme()
        #if os(macOS)
        .focusedValue(\.playerKeysYielded, true)
        #endif
        .testAnchor(TestID.Player.errorCard)
    }
}

// MARK: - No picture

/// At the top of the picture rather than centre stage: nothing has failed,
/// the stream is playing, there is just no picture in it to show.
struct PlayerNoVideoBanner: View {
    @Environment(PlayerModel.self) private var player
    @Binding var dismissed: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 2) {
                Text("No picture in this stream")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Text(player.noVideoDetail ?? "Its video is in a format this device can't decode. H.264 plays from anything; H.265 only from fMP4 segments, never from MPEG-TS; MPEG-2 not at all. Changing the container alone won't help — set the server sending this channel to transcode video to H.264.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button {
                dismissed = true
            } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(.white.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
            .accessibilityIdentifier(TestID.Player.noVideoDismiss)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlayBackdrop(RoundedRectangle(cornerRadius: PlayerOverlayText.corner, style: .continuous), opacity: 0.6)
        .padding(.horizontal, 16)
        .playerOverlayScheme()
        .testAnchor(TestID.Player.noVideoBanner)
    }
}

// MARK: - Up Next and skips

struct PlayerUpNextCard: View {
    @Environment(PlayerModel.self) private var player
    let title: String
    /// The item behind the title, for its still on a television; nil for a
    /// download.
    var next: BaseItem?
    var compact = false
    /// The count as last drawn, for the card to go on saying once there is
    /// nothing left to count.
    @State private var lastCount = 0

    var body: some View {
        Group {
            if PlayerMetrics.television { television } else { handheld }
        }
        .onChange(of: count, initial: true) { _, count in lastCount = count }
    }

    /// Whole seconds until the next episode starts. The card is still drawn
    /// while it fades out after its stream has closed, and a closed stream
    /// has no duration: `secondsRemaining` is infinite then, which `Int`
    /// traps on. The fading card keeps the number it had.
    private var count: Int {
        let seconds = player.secondsRemaining
        guard seconds.isFinite else { return lastCount }
        return Int(seconds.rounded(PlayerMetrics.television ? .up : .toNearestOrAwayFromZero))
    }

    /// With autoplay off the card is an offer, not a countdown: nothing
    /// starts when the episode ends, so it doesn't say when.
    private var startsByItself: Bool { player.prefs.autoplayNext }

    /// The next episode, counting down to itself: its still beside the
    /// words. No hint about the remote: Click plays it and Menu dismisses it,
    /// as everywhere else on the TV.
    private var television: some View {
        HStack(spacing: 26) {
            if let next {
                RemoteImage(url: Artwork.still(for: next, width: 480))
                    .frame(width: 280, height: 158)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(player.isStartingNext ? "STARTING…" : (startsByItself ? "UP NEXT IN \(count)" : "UP NEXT"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.link)
                Text(next?.title ?? title)
                    .font(next?.isEpisode == true ? Font.headline.titleRole(.episode) : .headline)
                    .lineLimit(2)
                if let next, next.isEpisode, next.episodeLabel != nil {
                    EpisodeLine.text(for: next, episode: false, font: .caption)
                        .lineLimit(1)
                }
            }
            .frame(width: 420, alignment: .leading)
        }
        .padding(26)
        .playerGlass(cornerRadius: 30)
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(Theme.accent, lineWidth: 3)
        )
        .playerOverlayScheme()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(TestID.Player.upNextCard)
    }

    private var handheld: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(player.isStartingNext
                 ? "Starting…"
                 : (startsByItself ? "Up next · in \(count)s" : "Up next"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))
                .accessibilityIdentifier(TestID.Player.upNextCountdown)
            Group {
                if let next, next.isEpisode {
                    EpisodeLine.text(for: next, font: .subheadline, tone: .picture)
                } else {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                }
            }
            .lineLimit(2)
            HStack(spacing: 10) {
                Button(PlayerOverlayText.label(mac: "Play Now", elsewhere: "Play now")) { Task { await player.playNextNow() } }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accentStrong)
                    .controlSize(.small)
                    .playerDefaultAction()
                    .accessibilityIdentifier(TestID.Player.upNextPlay)
                Button(PlayerOverlayText.label(mac: "Not Now", elsewhere: "Not now")) { player.cancelAutoplay() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .playerCancelAction()
                    .accessibilityIdentifier(TestID.Player.upNextCancel)
            }
        }
        .padding(14)
        .frame(maxWidth: compact ? 260 : 320, alignment: .leading)
        .overlayBackdrop(RoundedRectangle(cornerRadius: PlayerOverlayText.corner, style: .continuous), opacity: 0.65)
        .playerOverlayScheme()
        .testAnchor(TestID.Player.upNextCard)
    }
}

/// The connection can't carry what is playing, and what to do about it.
struct PlayerSlowStreamNotice: View {
    @Environment(PlayerModel.self) private var player

    var body: some View {
        VStack(spacing: 10) {
            Text("The connection can't keep up with this quality")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            if PlayerMetrics.television {
                Text("Swipe down, then pick a smaller stream under Quality.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                Button {
                    Task { await player.changeQuality(to: Quality.smallerStream(than: player.currentBitrate)) }
                } label: {
                    let title = PlayerOverlayText.label(mac: "Try a Smaller Stream", elsewhere: "Try a smaller stream")
                    if player.canTrySmallerStream { Text(title) } else { TranscodeUnavailableLabel(title: title) }
                }
                .disabled(!player.canTrySmallerStream)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentStrong)
                .controlSize(.small)
            }
        }
        .padding(14)
        .overlayBackdrop(RoundedRectangle(cornerRadius: PlayerOverlayText.corner, style: .continuous), opacity: 0.75)
        .playerOverlayScheme()
        .testAnchor(TestID.Player.slowStreamNotice)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, PlayerMetrics.television ? 120 : 80)
    }
}

struct PlayerSkipSegmentButton: View {
    let isOutro: Bool
    let action: () -> Void

    var body: some View {
        if PlayerMetrics.television {
            // Drawn focused, because a click is what it answers to; the
            // remote driver does the skipping.
            HStack(spacing: 14) {
                Image(systemName: "forward.end.fill")
                Text(isOutro ? "Skip Credits" : "Skip Intro")
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 34)
            .padding(.vertical, 20)
            .background(Capsule().fill(Theme.accent))
            .shadow(color: Theme.accent.opacity(0.5), radius: 20, y: 8)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Click to skip")
            .accessibilityIdentifier(isOutro ? TestID.Player.skipCredits : TestID.Player.skipIntro)
        } else {
            button
        }
    }

    private var button: some View {
        Button(action: action) {
            Label(
                PlayerOverlayText.label(mac: isOutro ? "Skip Credits" : "Skip Intro",
                                        elsewhere: isOutro ? "Skip credits" : "Skip intro"),
                systemImage: "forward.end.fill"
            )
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .overlayBackdrop(Capsule(), opacity: 0.6)
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help(isOutro ? "Skip the credits (S)" : "Skip the intro (S)")
        .accessibilityIdentifier(isOutro ? TestID.Player.skipCredits : TestID.Player.skipIntro)
        .playerOverlayScheme()
    }
}

// MARK: - Bitrate

/// The stream changing bitrate on its own: a small signal meter in the top
/// leading corner whose bars light (up) or go out (down) one by one, and the
/// new quality beside it, gone again in a few seconds. Never takes a touch.
/// Replaced the centred two-line capsule with its reason on 2026-12-16:
/// Scott wanted it smaller and out of the way.
struct PlayerBitrateBadge: View {
    @Environment(PlayerModel.self) private var player

    var body: some View {
        HStack {
            if let notice = player.bitrateNotice, player.isActive {
                BitrateBadge(notice: notice)
                    .id(notice.id)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            } else if player.slowLineWarning, player.isActive {
                SlowConnectionBadge()
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.25), value: player.bitrateNotice?.id)
        .animation(.easeOut(duration: 0.25), value: player.slowLineWarning)
    }
}

struct BitrateBadge: View {
    let notice: PlayerModel.BitrateNotice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Bars lit now. A step up arrives with two and climbs to four; a step
    /// down arrives with four and falls to two.
    @State private var lit: Int?

    private static let bars = 4
    private var scale: CGFloat { PlayerMetrics.television ? 2 : 1 }
    private var colour: Color { notice.isUp ? .green : .orange }

    var body: some View {
        HStack(spacing: 6 * scale) {
            SignalMeter(lit: lit ?? Self.lit(at: 0, up: notice.isUp), of: Self.bars, colour: colour, scale: scale)
            Text(notice.headline)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 9 * scale)
        .padding(.vertical, 5 * scale)
        .overlayBackdrop(Capsule(), opacity: 0.58)
        .playerOverlayScheme()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(notice.isUp ? "Quality up, \(notice.headline)" : "Quality down, \(notice.headline)")
        .accessibilityIdentifier(TestID.Player.bitrateBadge)
        .task(id: notice.id) {
            guard !reduceMotion else { lit = Self.lit(at: 2, up: notice.isUp); return }
            lit = Self.lit(at: 0, up: notice.isUp)
            for step in 1...2 {
                try? await Task.sleep(for: .milliseconds(step == 1 ? 350 : 300))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) { lit = Self.lit(at: step, up: notice.isUp) }
            }
        }
    }

    /// Bars lit at each step of the meter's move: 2, 3, 4 going up; 4, 3, 2
    /// going down.
    static func lit(at step: Int, up: Bool) -> Int {
        up ? 2 + step : bars - step
    }
}

/// The bars both badges draw.
struct SignalMeter: View {
    let lit: Int
    var of: Int = 4
    let colour: Color
    let scale: CGFloat

    var body: some View {
        HStack(alignment: .bottom, spacing: 2 * scale) {
            ForEach(0..<of, id: \.self) { bar in
                RoundedRectangle(cornerRadius: 1 * scale)
                    .fill(colour)
                    .frame(width: 3 * scale, height: CGFloat(4 + bar * 3) * scale)
                    .opacity(bar < lit ? 1 : 0.25)
            }
        }
        .frame(height: 13 * scale, alignment: .bottom)
    }
}

/// The connection looks too slow for the original, picked by hand: the
/// meter with one bar left and a "!", and no words (Scott's pick of six,
/// 2026-12-31). See `ConnectionWatch`.
struct SlowConnectionBadge: View {
    private var scale: CGFloat { PlayerMetrics.television ? 2 : 1 }

    var body: some View {
        HStack(alignment: .bottom, spacing: 3 * scale) {
            SignalMeter(lit: 1, colour: .orange, scale: scale)
            Text(verbatim: "!")
                .font(.system(size: 13 * scale, weight: .heavy, design: .rounded))
                .foregroundStyle(.orange)
                .frame(height: 13 * scale)
        }
        .padding(.horizontal, 9 * scale)
        .padding(.vertical, 6 * scale)
        .overlayBackdrop(Capsule(), opacity: 0.58)
        .playerOverlayScheme()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Slow connection")
        .accessibilityIdentifier(TestID.Player.slowConnectionBadge)
    }
}

// MARK: - Gesture feedback

/// The ripple a double-tap leaves on the half of the picture it skipped
/// towards: a disc that grows and fades, the TV app's.
struct SkipRippleView: View {
    let forward: Bool
    @State private var grown = false

    var body: some View {
        GeometryReader { geo in
            Circle()
                .fill(.white.opacity(grown ? 0 : 0.22))
                .frame(width: geo.size.height * 1.4, height: geo.size.height * 1.4)
                .scaleEffect(grown ? 1 : 0.5)
                .position(x: forward ? geo.size.width + geo.size.height * 0.2 : -geo.size.height * 0.2,
                          y: geo.size.height / 2)
                .onAppear {
                    withAnimation(.easeOut(duration: 0.3)) { grown = true }
                }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// "2×" while a finger holds the picture.
struct HoldSpeedBadge: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "forward.fill")
            Text("2×")
                .monospacedDigit()
        }
        .font(.subheadline.weight(.bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .playerMaterial(Capsule())
        .accessibilityLabel("Playing at double speed")
    }
}

// MARK: - Shared text and corners

enum PlayerOverlayText {
    /// Buttons are Title Case on a Mac and stay as they were elsewhere.
    static func label(mac: String, elsewhere: String) -> String {
        #if os(macOS)
        mac
        #else
        elsewhere
        #endif
    }

    /// Mac corners are tighter than a phone's cards.
    static var corner: CGFloat {
        #if os(macOS)
        10
        #else
        12
        #endif
    }
}
