//  Two things about downloaded music that only show with a second account
//  or a delete at the wrong moment:
//
//  - the index of what is known about the songs (stars, play counts, the
//    playlists kept whole) is each account's own, and nothing of one's is
//    read, sent or dropped under another's;
//  - deleting the song that is playing does not leave the player holding a
//    file that has gone: it carries on from the server, or with the next
//    song when there is no server, or stops.
//
//  The server is a stub; the songs are downloads made of silence.

#if !os(tvOS)
import XCTest
@testable import Aquarium

@MainActor
final class MusicAccountAndDeleteTests: XCTestCase {
    private var player: MusicPlayer { .shared }
    private var index: OfflineMusicIndex { .shared }
    private var savedAutoplay = true

    private static let otherUserId = "fedcba9876543210fedcba9876543210"

    private var other: SavedSession {
        SavedSession(
            server: ClientStub.server, userId: Self.otherUserId, userName: "Sam",
            deviceId: Preferences.shared.deviceId, serverId: nil
        )
    }

    override func setUp() async throws {
        MusicServer.install()
        _ = Keychain.store(token: "other-token", server: ClientStub.server, userId: Self.otherUserId)
        savedAutoplay = Preferences.shared.musicAutoplay
        Preferences.shared.musicAutoplay = false
        player.stop(tellServer: false)
        await index.ensureLoaded()
        serveNothing()
    }

    override func tearDown() async throws {
        player.stop(tellServer: false)
        _ = await MusicServer.setOffline(false)
        // The second account's index emptied, then the first's.
        await become(other)
        await MusicOnDevice.forgetEverything()
        await becomeTheFirst()
        await MusicOnDevice.forgetEverything()
        Preferences.shared.musicAutoplay = savedAutoplay
        Keychain.delete(server: ClientStub.server, userId: Self.otherUserId)
        Preferences.shared.forgetAccount(other)
        MusicServer.remove()
    }

    private func serveNothing() {
        MusicServer.answer { call in
            if call.path.hasPrefix("/UserFavoriteItems/") { return .ok }
            if call.path.hasPrefix("/Sessions/Playing") { return .ok }
            if call.path == "/Items" { return .items([]) }
            return nil
        }
    }

    private func become(_ account: SavedSession) async {
        Preferences.shared.session = account
        DownloadManager.shared.sessionChanged()
        await index.ensureLoaded()
    }

    private func becomeTheFirst() async {
        await become(SavedSession(
            server: ClientStub.server, userId: ClientStub.userId, userName: "stub",
            deviceId: Preferences.shared.deviceId, serverId: nil
        ))
    }

    private func local(_ id: String, seconds: Double = 120) -> BaseItem {
        let song = MusicFixture.song(id, artist: "Artist", artistId: "id-artist", genres: ["Rock"], seconds: seconds)
        MusicOnDevice.add(song, fileSeconds: seconds)
        return song
    }

    // MARK: The index is each account's own

    func testEachAccountHasItsOwnFile() {
        let a = OfflineMusicIndex.file(for: "http://one|aaa")
        let b = OfflineMusicIndex.file(for: "http://one|bbb")
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, OfflineMusicIndex.file(for: nil))
        XCTAssertEqual(a, OfflineMusicIndex.file(for: "http://one|aaa"), "the same every launch")
        XCTAssertFalse(a.lastPathComponent.contains("http"), "the server's address is not spelt out in a file name")
    }

    func testOneAccountsStarsAndCountsAreNotTheNextOnes() async {
        // Both on the device: a refresh forgets what it knows of a song that
        // isn't, and the hosting app makes one of its own whenever it finds
        // the server again, which an earlier test here can leave it doing.
        // One is made below under each account, so it is there every time.
        MusicOnDevice.add([MusicFixture.song("s1"), MusicFixture.song("s2")])
        index.note([MusicFixture.song("s1", plays: 9, favorite: true)])
        XCTAssertEqual(index.facts["s1"]?.favorite, true)

        await become(other)
        XCTAssertNil(index.facts["s1"], "the first account's star was shown to the second")
        index.note([MusicFixture.song("s2", plays: 1, favorite: false)])
        await index.refresh(force: true)

        await becomeTheFirst()
        await index.refresh(force: true)
        XCTAssertEqual(index.facts["s1"]?.favorite, true, "and is there again when the first is back")
        XCTAssertEqual(index.facts["s1"]?.playCount, 9)
        XCTAssertNil(index.facts["s2"])

        await become(other)
        XCTAssertNotNil(index.facts["s2"])
    }

    func testAStarGivenOfflineIsNotSentUnderAnotherAccountsName() async {
        MusicOnDevice.add(MusicFixture.song("s1"))
        index.note([MusicFixture.song("s1", favorite: false)])
        index.setFavorite("s1", true, pending: true)
        XCTAssertEqual(index.facts["s1"]?.pendingFavorite, true)

        await become(other)
        await index.refresh(force: true)
        XCTAssertTrue(MusicServer.calls.filter { $0.path.hasPrefix("/UserFavoriteItems/") }.isEmpty,
                      "the first account's star went to the server as the second's")

        await becomeTheFirst()
        XCTAssertEqual(index.facts["s1"]?.pendingFavorite, true, "still waiting for its own account")
        await index.refresh(force: true)
        XCTAssertEqual(MusicServer.calls.filter { $0.path.hasPrefix("/UserFavoriteItems/") }.count, 1)
        XCTAssertNil(index.facts["s1"]?.pendingFavorite)
    }

    func testThePageIsToldWhenTheIndexBecomesAnotherAccounts() async {
        index.note([MusicFixture.song("s1", favorite: true)])
        let before = index.revision
        // Only the session changes, as at any switch: nobody calls the index.
        Preferences.shared.session = other
        await eventually("the index is the second account's") { index.revision != before && index.facts["s1"] == nil }
    }

    func testWhatIsSaidWhenAFollowedPlaylistsNewSongsDoNotFit() {
        let verdict = DownloadManager.SpaceVerdict(needed: 3_000_000_000, free: 1_000_000_000, fits: false, alternatives: [])
        let many = OfflineMusicIndex.noRoomNote(playlist: "Road Trip", songs: 12, verdict: verdict)
        XCTAssertTrue(many.hasPrefix("12 new songs in Road Trip weren't downloaded: they need about "))
        XCTAssertTrue(many.hasSuffix(" free."))
        let one = OfflineMusicIndex.noRoomNote(playlist: "Road Trip", songs: 1, verdict: verdict)
        XCTAssertTrue(one.hasPrefix("1 new song in Road Trip wasn't downloaded: it needs about "))
    }

    // MARK: Deleting the song that is playing

    func testDeletingThePlayingSongWithNoServerMovesOnToTheNext() async throws {
        let first = local("first"), second = local("second")
        player.play([first, second])
        await eventually("the first opened") { player.isPlaying && !player.isBuffering }
        let cut = await MusicServer.setOffline(true)
        try XCTSkipUnless(cut, "the client would not go offline here")

        DownloadManager.shared.delete("first")

        await eventually("the next song is playing") { player.current?.Id == "second" && player.isPlaying }
        XCTAssertTrue(player.isLocal)
        XCTAssertFalse(player.hasOpen(downloaded: "first"))
        XCTAssertNil(DownloadManager.shared.record(for: "first"))
    }

    func testDeletingTheOnlySongWithNoServerStopsThePlayer() async throws {
        player.play([local("only")])
        await eventually("it opened") { player.isPlaying && !player.isBuffering }
        let cut = await MusicServer.setOffline(true)
        try XCTSkipUnless(cut, "the client would not go offline here")

        DownloadManager.shared.delete("only")

        await eventually("the player stopped") { !player.isPlaying && !player.hasOpen(downloaded: "only") }
        XCTAssertNil(player.errorMessage, "ended cleanly, not as a file that would not open")
    }

    func testDeletingThePlayingSongWithAServerAsksTheServerForIt() async {
        let first = local("first"), second = local("second")
        player.play([first, second])
        await eventually("the first opened") { player.isPlaying && !player.isBuffering }
        let before = MusicServer.calls.count

        DownloadManager.shared.delete("first")

        // The stub has no stream to give, so what follows is the player's
        // ordinary handling of a song the server cannot open; what matters
        // here is that it let go of the file and went to the server for the
        // same song rather than playing on from a file that is gone.
        await eventually("the copy on the device was let go") { !player.hasOpen(downloaded: "first") }
        await eventually("the server was asked for the song") {
            MusicServer.calls.dropFirst(before).contains { $0.path.contains("first") }
        }
        XCTAssertTrue(player.isActive)
    }

    func testDeletingTheSongMadeReadyToFollowDoesNotDisturbTheOnePlaying() async {
        let first = local("first"), second = local("second"), third = local("third")
        player.play([first, second, third])
        await eventually("the first opened and the second is ready") {
            player.isPlaying && player.hasOpen(downloaded: "second")
        }
        DownloadManager.shared.delete("second")
        await settle()
        XCTAssertEqual(player.current?.Id, "first")
        XCTAssertTrue(player.isPlaying)
        XCTAssertTrue(player.isLocal)
        XCTAssertFalse(player.hasOpen(downloaded: "second"))
    }
}
#endif
