//  The Mac's Dock icon choice (`MacDockIcon`, Views/AppIconSettingsView.swift):
//  kept in defaults, read back as the shelf's choice, drawn with a Mac icon's
//  margin. Added 2026-12-17 with the icon picker on the Mac.

#if os(macOS)
import XCTest
@testable import Aquarium

@MainActor
final class MacDockIconTests: MacUnitTestCase {
    private static let suite = "MacDockIconTests"
    private let defaults = UserDefaults(suiteName: MacDockIconTests.suite)!

    override func setUp() async throws {
        try await super.setUp()
        defaults.removePersistentDomain(forName: Self.suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: Self.suite)
        try await super.tearDown()
    }

    func testAChoiceIsKeptAndTheOriginalIsNoValue() throws {
        let icon = try XCTUnwrap(AppIconChoice.all.first { $0.iconName != nil })
        XCTAssertNil(MacDockIcon.saved(defaults), "nothing kept to begin with")
        MacDockIcon.save(icon.iconName, defaults)
        XCTAssertEqual(MacDockIcon.saved(defaults), icon.iconName)
        XCTAssertEqual(AppIconChoice.named(MacDockIcon.saved(defaults)), icon)
        MacDockIcon.save(nil, defaults)
        XCTAssertNil(defaults.object(forKey: MacDockIcon.key), "the original leaves nothing behind")
    }

    func testAnUnknownOrMissingNameIsTheOriginal() {
        XCTAssertEqual(AppIconChoice.named(nil), .classic)
        XCTAssertEqual(AppIconChoice.named("AppIcon-NoSuchIcon"), .classic, "an icon dropped from the catalog")
    }

    /// Every icon on the shelves has a preview the Dock can be drawn from.
    func testEveryIconHasAPreviewToDraw() {
        for icon in AppIconChoice.all {
            XCTAssertNotNil(NSImage(named: icon.preview), "\(icon.title) has no preview \(icon.preview)")
        }
    }

    /// Drawn into a square canvas with the margin every Dock icon has, so it
    /// isn't bigger than its neighbours.
    func testTheDockImageHasAMacIconsMargin() throws {
        let icon = try XCTUnwrap(AppIconChoice.all.first { $0.iconName != nil })
        let image = try XCTUnwrap(MacDockIcon.image(for: icon, side: 256))
        XCTAssertEqual(image.size, NSSize(width: 256, height: 256))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let w = bitmap.pixelsWide
        XCTAssertEqual(bitmap.colorAt(x: 2, y: 2)?.alphaComponent ?? 1, 0, accuracy: 0.01, "the corner is clear")
        XCTAssertGreaterThan(bitmap.colorAt(x: w / 2, y: w / 2)?.alphaComponent ?? 0, 0.9, "the middle is drawn")
        XCTAssertEqual(MacDockIcon.shapeShare, 824.0 / 1024.0, accuracy: 0.0001)
    }
}
#endif
