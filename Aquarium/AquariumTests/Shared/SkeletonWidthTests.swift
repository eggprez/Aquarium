//  What a page shows while it loads is never wider than the page.
//
//  A vertical scroll view grows to fit content wider than itself, and what is
//  pinned over it (the search field) grows with it. Four fixed covers are
//  wider than any phone, so Music and Audiobooks were drawn wider than the
//  screen until their shelves arrived, then snapped back (2026-12-24).

import XCTest
import SwiftUI
@testable import Aquarium

@MainActor
final class SkeletonWidthTests: XCTestCase {
    /// From a phone with Display Zoom (and an iPad's narrowest window) up to
    /// an iPad's page column; the Duo's front screen is 466.
    #if os(tvOS)
    private let widths: [CGFloat] = [1280, 1920]
    #else
    private let widths: [CGFloat] = [320, 375, 402, 440, 466, 600, 744]
    #endif

    private func width<V: View>(of view: V, in page: CGFloat) -> CGFloat {
        let size = CGSize(width: page, height: 800)
        #if os(macOS)
        return NSHostingController(rootView: view).sizeThatFits(in: size).width
        #else
        return UIHostingController(rootView: view).sizeThatFits(in: size).width
        #endif
    }

    private func assertFits<V: View>(_ name: String, _ view: V, file: StaticString = #filePath, line: UInt = #line) {
        for page in widths {
            let scroll = ScrollView { view }
            XCTAssertLessThanOrEqual(width(of: scroll, in: page), page + 0.5,
                                     "\(name) widens a page \(page) points wide", file: file, line: line)
        }
    }

    func testShelvesOfPostersAndStillsKeepToThePage() {
        assertFits("posters", SkeletonShelf())
        assertFits("stills", SkeletonShelf(wide: true))
        assertFits("posters under a heading already drawn", SkeletonShelf(heading: false))
    }

    func testListsGridsAndTheHeroKeepToThePage() {
        assertFits("a list", SkeletonList(count: 3))
        assertFits("a grid", SkeletonGrid(count: 6))
        assertFits("the hero", SkeletonHero())
    }

    #if os(iOS) || os(macOS)
    func testMusicAndAudiobookPlaceholdersKeepToThePage() {
        assertFits("covers", SkeletonShelf(squareWidth: MusicMetrics.tileWidth))
        assertFits("a grid of covers", AlbumGrid(items: [], pendingCount: 6) { _ in })
        assertFits("an album's header", CollectionHeaderSkeleton())
    }
    #endif

    /// A bar still takes the width it is given where there is room for it.
    func testABarIsAsWideAsItSaysWhereThereIsRoom() {
        XCTAssertEqual(width(of: SkeletonBar(width: 140), in: 600), 140, accuracy: 0.5)
        XCTAssertEqual(width(of: SkeletonBar(width: 140), in: 100), 100, accuracy: 0.5)
        XCTAssertEqual(width(of: SkeletonBar(), in: 600), 600, accuracy: 0.5)
    }
}
