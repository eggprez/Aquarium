//  The Mac's Music menu (2026-12-17): the music player's transport in the
//  menu bar, as Music keeps its own in Controls. Apart from Playback, which
//  is the video player's and binds its bare keys only while the player
//  window is in front; these use ⌥⌘ so they work from any window without
//  taking a key a page or a text field wants. The keyboard's own media keys
//  already reach the music player through `NowPlaying`.

#if os(macOS)
import SwiftUI

struct MusicCommands: Commands {
    let music: MusicPlayer

    var body: some Commands {
        CommandMenu("Music") {
            Button(music.isPlaying ? "Pause" : "Play") { music.togglePlayPause() }
                .keyboardShortcut("p", modifiers: [.option, .command])
                .disabled(!music.isActive)
                .accessibilityIdentifier(TestID.MusicMenu.playPause)
            Button("Next") { music.skipNext() }
                .keyboardShortcut(.rightArrow, modifiers: [.option, .command])
                .disabled(!music.isActive || !music.hasNext)
                .accessibilityIdentifier(TestID.MusicMenu.next)
            Button("Previous") { music.skipPrevious() }
                .keyboardShortcut(.leftArrow, modifiers: [.option, .command])
                .disabled(!music.isActive)
                .accessibilityIdentifier(TestID.MusicMenu.previous)
            Divider()
            Toggle("Shuffle", isOn: Binding(get: { music.isShuffled }, set: { _ in music.toggleShuffle() }))
                .disabled(!music.isActive)
                .accessibilityIdentifier(TestID.MusicMenu.shuffle)
            Picker("Repeat", selection: Binding(get: { music.repeatMode }, set: { music.repeatMode = $0 })) {
                Text("Off").tag(MusicPlayer.RepeatMode.off)
                Text("All").tag(MusicPlayer.RepeatMode.all)
                Text("One").tag(MusicPlayer.RepeatMode.one)
            }
            .disabled(!music.isActive)
            .accessibilityIdentifier(TestID.MusicMenu.repeatMode)
            Divider()
            Button("Show Now Playing") { NowPlayingPresentation.shared.isPresented = true }
                .keyboardShortcut("n", modifiers: [.option, .command])
                .disabled(!music.isActive)
                .accessibilityIdentifier(TestID.MusicMenu.nowPlaying)
            Button("Stop") { _ = music.stop() }
                .disabled(!music.isActive)
                .accessibilityIdentifier(TestID.MusicMenu.stop)
        }
    }
}
#endif
