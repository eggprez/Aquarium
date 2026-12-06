//  The server's configuration, for the dashboard's phase 5 UI tests.
//
//  The QA server is shared, and every other suite depends on its
//  transcoding, network, general and Live TV settings: these tests never
//  save any of them. They read them, to check a page shows the server's
//  values, and `Guard` holds a copy taken before the test and puts any
//  difference back afterwards (failing the test), should a run ever save one
//  by mistake. The one value a test really changes is the branding sign-in
//  message (`LoginDisclaimer`), which only the web client's sign-in page
//  shows: recorded first, and put back in tearDown however the test ended.

import Foundation
import XCTest

enum AdminTestConfig {
    /// A configuration object as the server has it: nil is the general one.
    static func object(_ key: String?, _ api: JellyfinAPI) -> [String: Any] {
        let path = key.map { "/System/Configuration/\($0)" } ?? "/System/Configuration"
        return ((try? api.json(path)) as? [String: Any]) ?? [:]
    }

    /// A value of an object, as a page shows it.
    static func shown(_ key: String?, _ field: String, _ api: JellyfinAPI) -> String {
        switch object(key, api)[field] {
        case let n as NSNumber: n.stringValue
        case let s as String: s
        default: ""
        }
    }

    /// A sign-in message of this suite's own.
    static func freshMessage() -> String { "\(AdminTestItems.root)\(QA.suite)-msg-\(Int(Date().timeIntervalSince1970))" }

    static func signInMessage(_ api: JellyfinAPI) -> String? { object("branding", api)["LoginDisclaimer"] as? String }

    /// Copies of objects taken before a test, and the check that puts them
    /// back after it.
    struct Guard {
        let api: JellyfinAPI
        private let saved: [String: NSDictionary]

        init(_ keys: [String?], _ api: JellyfinAPI) {
            self.api = api
            var saved: [String: NSDictionary] = [:]
            for key in keys { saved[key ?? ""] = AdminTestConfig.object(key, api) as NSDictionary }
            self.saved = saved
        }

        /// Puts back any object that differs from its copy and says which
        /// did. Returns the keys that had changed.
        @discardableResult
        func restore(file: StaticString = #filePath, line: UInt = #line) -> [String] {
            var changed: [String] = []
            for (key, original) in saved where original.count > 0 {
                let now = AdminTestConfig.object(key.isEmpty ? nil : key, api) as NSDictionary
                // No answer (a revoked token answers 401) is not a change:
                // nothing is sent, and the test says it couldn't check.
                guard now.count > 0 else {
                    XCTFail("couldn't read the QA server's \(key.isEmpty ? "general" : key) configuration back to check it", file: file, line: line)
                    continue
                }
                guard now != original else { continue }
                changed.append(key.isEmpty ? "general" : key)
                let path = key.isEmpty ? "/System/Configuration" : "/System/Configuration/\(key)"
                _ = try? api.request("POST", path, body: original)
            }
            if !changed.isEmpty {
                XCTFail("the test changed the QA server's \(changed.joined(separator: ", ")) configuration; put back", file: file, line: line)
            }
            return changed
        }
    }

    /// The branding object as it was, put back whatever the test did.
    /// Never sends an empty object: a copy that couldn't be read, or a
    /// server that can't be read now, leaves the branding as it is.
    static func restoreBranding(_ original: [String: Any], _ api: JellyfinAPI) {
        guard !original.isEmpty else { return }
        let now = object("branding", api) as NSDictionary
        if now.count > 0, now != original as NSDictionary {
            _ = try? api.request("POST", "/System/Configuration/branding", body: original)
        }
    }
}
