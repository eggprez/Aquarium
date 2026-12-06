//  Which tracks to ask the server for, from the file's own list.

import XCTest
@testable import Aquarium

final class TrackPreferenceTests: XCTestCase {
    private func stream(_ index: Int, _ type: String, lang: String?, forced: Bool = false, isDefault: Bool = false) -> MediaStream {
        MediaStream(Index: index, type: type, Language: lang, IsDefault: isDefault, IsForced: forced)
    }

    /// English default audio, Japanese audio, English and Japanese subtitles
    /// plus an English forced track.
    private var film: MediaSource {
        MediaSource(
            MediaStreams: [
                stream(0, "Video", lang: nil),
                stream(1, "Audio", lang: "eng", isDefault: true),
                stream(2, "Audio", lang: "jpn"),
                stream(3, "Subtitle", lang: "eng"),
                stream(4, "Subtitle", lang: "eng", forced: true),
                stream(5, "Subtitle", lang: "jpn"),
            ],
            DefaultAudioStreamIndex: 1
        )
    }

    private func choose(saved: Preferences.TrackChoice? = nil, audio: String = "", sub: String = "", forcedOnly: Bool = false)
        -> (audio: Int?, subtitle: Int?) {
        TrackPreference.preferredStreams(
            in: film, saved: saved,
            settings: .init(audioLanguage: audio, subtitleLanguage: sub, forcedSubtitlesOnly: forcedOnly))
    }

    func testNothingSetLeavesEverythingToTheServer() {
        let c = choose()
        XCTAssertNil(c.audio)
        XCTAssertNil(c.subtitle)
    }

    func testDefaultAudioIsLeftUnnamed() {
        XCTAssertNil(choose(audio: "en").audio, "the server sends it anyway; naming it could cost the direct play")
    }

    func testAudioLanguageFromSettings() {
        XCTAssertEqual(choose(audio: "jpn").audio, 2)
    }

    func testSavedChoiceBeatsSettings() {
        let c = choose(saved: .init(audio: "jpn", sub: "jpn"), audio: "en", sub: "en")
        XCTAssertEqual(c.audio, 2)
        XCTAssertEqual(c.subtitle, 5)
    }

    func testSubtitleOffIsSaidOutLoud() {
        XCTAssertEqual(choose(sub: "off").subtitle, -1)
        XCTAssertEqual(choose(saved: .init(audio: nil, sub: "off")).subtitle, -1)
    }

    func testForcedOnlyPicksTheForcedTrackOfTheSound() {
        XCTAssertEqual(choose(sub: TrackPreference.forcedOnly).subtitle, 4, "English sound, English forced track")
    }

    func testForcedOnlyWithNoForcedTrackForTheSoundIsNone() {
        // Japanese sound: the forced track is English, which is no help.
        XCTAssertEqual(choose(audio: "jpn", sub: TrackPreference.forcedOnly).subtitle, -1)
    }

    func testForcedOnlyTakesAForcedTrackWithNoLanguage() {
        let source = MediaSource(
            MediaStreams: [
                stream(1, "Audio", lang: "eng", isDefault: true),
                stream(2, "Subtitle", lang: "eng"),
                stream(3, "Subtitle", lang: nil, forced: true),
            ],
            DefaultAudioStreamIndex: 1
        )
        let c = TrackPreference.preferredStreams(
            in: source, saved: nil, settings: .init(subtitleLanguage: TrackPreference.forcedOnly))
        XCTAssertEqual(c.subtitle, 3)
    }

    func testPlainSubtitlePreferredOverForced() {
        XCTAssertEqual(choose(sub: "en").subtitle, 3)
    }

    func testForcedOnlyWhenAudioAlreadyMatches() {
        XCTAssertEqual(choose(audio: "en", sub: "en", forcedOnly: true).subtitle, 4)
        XCTAssertEqual(choose(audio: "jpn", sub: "en", forcedOnly: true).subtitle, 4, "the sound is in the preferred language, so only the signs")
        XCTAssertEqual(choose(audio: "fra", sub: "en", forcedOnly: true).subtitle, 3, "a language the file lacks: the sound isn't understood, so the full track")
    }

    func testSavedLanguageTheFileLacksFallsThroughToSettings() {
        XCTAssertEqual(choose(saved: .init(audio: "fra", sub: "fra"), audio: "jpn", sub: "jpn").subtitle, 5)
    }

    func testDefaultSubtitleInsideAnMP4IsLeftUnnamed() {
        var s = film
        s.MediaStreams?[3].Codec = "mov_text"
        s.DefaultSubtitleStreamIndex = 3
        let c = TrackPreference.preferredStreams(in: s, saved: nil, settings: .init(subtitleLanguage: "en"))
        XCTAssertNil(c.subtitle, "AVPlayer reads it from the file; naming it would cost the direct play")
    }

    func testDefaultSRTIsStillNamed() {
        var s = film
        s.MediaStreams?[3].Codec = "subrip"
        s.DefaultSubtitleStreamIndex = 3
        let c = TrackPreference.preferredStreams(in: s, saved: nil, settings: .init(subtitleLanguage: "en"))
        XCTAssertEqual(c.subtitle, 3, "unasked, the server never puts it in the stream")
    }

    func testForcedOnlyNamesAForcedDefault() {
        var s = film
        s.MediaStreams?[4].Codec = "subrip"
        s.DefaultSubtitleStreamIndex = 4
        let c = TrackPreference.preferredStreams(
            in: s, saved: nil, settings: .init(subtitleLanguage: TrackPreference.forcedOnly))
        XCTAssertEqual(c.subtitle, 4)
    }

    // MARK: Which soundtrack a language means

    private func audio(_ index: Int, lang: String?, title: String? = nil, display: String? = nil, isDefault: Bool = false) -> MediaStream {
        MediaStream(Index: index, type: "Audio", Language: lang, DisplayTitle: display, Title: title, IsDefault: isDefault)
    }

    private func pick(_ streams: [MediaStream], _ language: String, defaultIndex: Int? = nil) -> (audio: Int?, subtitle: Int?) {
        TrackPreference.preferredStreams(
            in: MediaSource(MediaStreams: streams, DefaultAudioStreamIndex: defaultIndex), saved: nil,
            settings: .init(audioLanguage: language))
    }

    /// The download that started this: the file's default soundtrack was the
    /// wrong language and the right one was tagged "en", not "eng".
    func testATwoLetterTagIsFound() {
        let streams = [audio(1, lang: "ja", isDefault: true), audio(2, lang: "en")]
        XCTAssertEqual(pick(streams, "eng", defaultIndex: 1).audio, 2)
        XCTAssertEqual(pick([audio(1, lang: "en", isDefault: true), audio(2, lang: "ja")], "jpn", defaultIndex: 1).audio, 2)
    }

    func testATrackWithNoTagIsFoundByItsName() {
        let streams = [audio(1, lang: nil, title: "Japanese", isDefault: true), audio(2, lang: "und", title: "English 5.1")]
        XCTAssertEqual(pick(streams, "eng", defaultIndex: 1).audio, 2)
        let shown = [audio(1, lang: "jpn", isDefault: true), audio(2, lang: nil, display: "English - AAC - Stereo")]
        XCTAssertEqual(pick(shown, "eng", defaultIndex: 1).audio, 2, "the server's display title counts as the name")
    }

    func testACommentaryIsPassedOverForTheFilmsOwnSound() {
        let streams = [
            audio(1, lang: "jpn", isDefault: true),
            audio(2, lang: "eng", title: "Director's Commentary"),
            audio(3, lang: "eng", title: "Audio Description"),
            audio(4, lang: "eng", title: "Surround 5.1"),
        ]
        XCTAssertEqual(pick(streams, "eng", defaultIndex: 1).audio, 4)
    }

    func testACommentaryIsBetterThanTheWrongLanguage() {
        let streams = [audio(1, lang: "jpn", isDefault: true), audio(2, lang: "eng", title: "Commentary")]
        XCTAssertEqual(pick(streams, "eng", defaultIndex: 1).audio, 2)
    }

    func testTheFilesDefaultWinsAmongTracksInTheLanguage() {
        let streams = [audio(1, lang: "eng", title: "Stereo"), audio(2, lang: "eng", title: "5.1", isDefault: true)]
        XCTAssertNil(pick(streams, "eng", defaultIndex: 2).audio, "the default is already English, so nothing is named")
    }

    func testALanguageTheFileLacksLeavesTheDefault() {
        XCTAssertNil(pick([audio(1, lang: "jpn", isDefault: true), audio(2, lang: "kor")], "eng", defaultIndex: 1).audio)
    }

    // MARK: Downloads

    /// Settings → Downloads → Audio language: the player's language unless
    /// told otherwise.
    @MainActor
    func testTheDownloadLanguageFollowsPlaybackUntilSet() {
        let prefs = Preferences.shared
        let before = (prefs.audioLanguage, prefs.downloadAudioLanguage)
        defer { (prefs.audioLanguage, prefs.downloadAudioLanguage) = before }

        prefs.audioLanguage = "jpn"
        prefs.downloadAudioLanguage = Languages.sameAsPlayback
        XCTAssertEqual(prefs.resolvedDownloadAudioLanguage, "jpn")
        prefs.downloadAudioLanguage = "eng"
        XCTAssertEqual(prefs.resolvedDownloadAudioLanguage, "eng")
        prefs.downloadAudioLanguage = ""
        XCTAssertEqual(prefs.resolvedDownloadAudioLanguage, "", "the file's own choice, whatever the player prefers")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "download_audio_lang"), "")
    }

    @MainActor
    func testADownloadIsAskedForInItsLanguage() {
        let source = MediaSource(
            MediaStreams: [audio(1, lang: "ja", isDefault: true), audio(2, lang: "en-US"), audio(3, lang: "en", title: "Commentary")],
            DefaultAudioStreamIndex: 1)
        let tracks = JellyfinClient.downloadTracks(
            in: source, saved: nil, settings: .init(audioLanguage: "eng"), reencodesPicture: true)
        XCTAssertEqual(tracks.audio, 2)
        XCTAssertNil(tracks.burnIn)
    }
}
