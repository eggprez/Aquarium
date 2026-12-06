//  Throwaway libraries and API keys for the dashboard's phase 4 tests.
//
//  The tests make these through the app and only ever touch ones whose name
//  starts with `aqtest-ui-<suite>-`: never the QA server's own libraries,
//  its plugins, or the keys other things use (qa-livetv, Seerr). Each test
//  removes its own in tearDown (through the API, should the test have failed
//  before the app removed it), and `sweep` clears what a crashed run left:
//  only this suite's, and only ones more than ten minutes old, so the same
//  suite running on another simulator isn't disturbed.
//
//  A throwaway library points at the QA folder's empty `aqtest-folders/one`
//  and `two` (made here if missing; see the QA README), so a scan of it finds
//  nothing and takes no time.

import Foundation
import XCTest

enum AdminTestItems {
    static let root = "aqtest-ui-"
    static func prefix(_ kind: String) -> String { "\(root)\(QA.suite)-\(kind)-" }

    /// A new name: this suite's prefix, the kind ("lib", "librn", "key")
    /// and the time, in seconds.
    static func freshName(_ kind: String) -> String { "\(prefix(kind))\(Int(Date().timeIntervalSince1970))" }

    /// Whether a name is this suite's of `kind` and older than ten minutes.
    private static func isStale(_ name: String, kind: String) -> Bool {
        let p = prefix(kind)
        // The first ten digits: a garbled rename can leave more after them.
        guard name.hasPrefix(p), let stamp = Int(name.dropFirst(p.count).prefix(10)) else { return false }
        return Int(Date().timeIntervalSince1970) - stamp > 600
    }

    // MARK: Libraries

    static func libraries(_ api: JellyfinAPI) -> [[String: Any]] {
        ((try? api.json("/Library/VirtualFolders")) as? [[String: Any]]) ?? []
    }

    static func library(named name: String, _ api: JellyfinAPI) -> [String: Any]? {
        libraries(api).first { $0["Name"] as? String == name }
    }

    static func locations(of name: String, _ api: JellyfinAPI) -> [String] {
        library(named: name, api)?["Locations"] as? [String] ?? []
    }

    /// Remove a test library by name. Refuses any name without the prefix.
    static func removeLibrary(named name: String, _ api: JellyfinAPI) {
        guard name.hasPrefix(root), library(named: name, api) != nil else { return }
        _ = try? api.request("DELETE", "/Library/VirtualFolders?\(query(["name": name, "refreshLibrary": "false"]))")
    }

    /// Remove every test library whose name starts with one of `names`: the
    /// test's own, and any a fumbled rename left with more after it.
    static func removeLibraries(startingWith names: [String], _ api: JellyfinAPI) {
        let all = libraries(api).compactMap { $0["Name"] as? String }
        for name in all where names.contains(where: { name.hasPrefix($0) }) {
            removeLibrary(named: name, api)
        }
    }

    /// The QA folder on the server's disk, from where its Movies library is
    /// (`…/AquariumQA/media/movies`).
    static func qaFolder(_ api: JellyfinAPI) -> String? {
        for location in libraries(api).flatMap({ $0["Locations"] as? [String] ?? [] }) {
            if let range = location.range(of: "/AquariumQA/") {
                return String(location[..<range.upperBound].dropLast())
            }
        }
        return nil
    }

    /// The two empty folders a throwaway library uses, made if missing.
    static func folders(_ api: JellyfinAPI) -> (one: String, two: String)? {
        guard let qa = qaFolder(api) else { return nil }
        let one = qa + "/aqtest-folders/one", two = qa + "/aqtest-folders/two"
        for path in [one, two] {
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        return (one, two)
    }

    // MARK: API keys

    static func keys(_ api: JellyfinAPI) -> [[String: Any]] {
        (((try? api.json("/Auth/Keys")) as? [String: Any])?["Items"] as? [[String: Any]]) ?? []
    }

    static func key(app: String, _ api: JellyfinAPI) -> [String: Any]? {
        keys(api).first { $0["AppName"] as? String == app }
    }

    /// Revoke every key with this app name. Refuses any name without the prefix.
    static func revokeKeys(app: String, _ api: JellyfinAPI) {
        guard app.hasPrefix(root) else { return }
        for key in keys(api) where key["AppName"] as? String == app {
            if let token = key["AccessToken"] as? String, !token.isEmpty {
                _ = try? api.request("DELETE", "/Auth/Keys/\(token)")
            }
        }
    }

    // MARK: Leftovers

    /// This suite's leftovers from earlier runs, more than ten minutes old.
    static func sweep(_ api: JellyfinAPI) {
        for library in libraries(api) {
            guard let name = library["Name"] as? String else { continue }
            if isStale(name, kind: "lib") || isStale(name, kind: "librn") { removeLibrary(named: name, api) }
        }
        for key in keys(api) {
            guard let app = key["AppName"] as? String, isStale(app, kind: "key") else { continue }
            revokeKeys(app: app, api)
        }
    }

    #if os(iOS)
    /// Empties a text field and types `text`. Select All from the edit menu
    /// (a tap alone can leave the caret mid-name, and Delete then leaves the
    /// tail), else the caret to the end and Delete for every character.
    static func replaceText(in field: XCUIElement, with text: String, _ app: XCUIApplication,
                            file: StaticString = #filePath, line: UInt = #line) {
        field.tap()
        func held() -> String {
            let value = (field.value as? String) ?? ""
            return value == field.placeholderValue ? "" : value
        }
        for _ in 0..<3 where !held().isEmpty {
            field.press(forDuration: 1.2)
            let all = app.menuItems["Select All"]
            if all.waitForExistence(timeout: 3) {
                all.tap()
                field.typeText(XCUIKeyboardKey.delete.rawValue)
            } else {
                field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: held().count))
            }
        }
        XCTAssertEqual(held(), "", "the field never emptied", file: file, line: line)
        if !text.isEmpty { field.typeText(text) }
        XCTAssertEqual(held(), text, "the field doesn't hold what was typed", file: file, line: line)
    }
    #endif

    static func query(_ items: [String: String]) -> String {
        var comps = URLComponents()
        comps.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return (comps.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
    }
}
