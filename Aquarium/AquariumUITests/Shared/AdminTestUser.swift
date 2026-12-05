//  Throwaway users for the dashboard's Users tests (phase 3).
//
//  The tests create their users through the app and only ever touch users
//  whose name starts with `aqtest-ui-<suite>-`: never suite-admin, the
//  per-device qa-* accounts or anything else on the shared QA server. Each
//  test deletes its own user in tearDown (through the API, should the test
//  have failed before the app deleted it), and `sweep` clears what a crashed
//  run left: only this suite's, and only ones more than ten minutes old, so a
//  run of the same suite on another simulator isn't disturbed.

import Foundation
import XCTest

enum AdminTestUser {
    static let root = "aqtest-ui-"
    static var prefix: String { "\(root)\(QA.suite)-" }

    /// A new name: this suite's prefix and the time, in seconds.
    static func freshName() -> String { "\(prefix)\(Int(Date().timeIntervalSince1970))" }

    static func all(_ api: JellyfinAPI) -> [[String: Any]] {
        ((try? api.json("/Users")) as? [[String: Any]]) ?? []
    }

    static func user(named name: String, _ api: JellyfinAPI) -> [String: Any]? {
        all(api).first { $0["Name"] as? String == name }
    }

    static func policy(named name: String, _ api: JellyfinAPI) -> [String: Any]? {
        user(named: name, api)?["Policy"] as? [String: Any]
    }

    /// Delete a test user by name. Refuses any name without the prefix.
    static func delete(named name: String, _ api: JellyfinAPI) {
        guard name.hasPrefix(root), let id = user(named: name, api)?["Id"] as? String else { return }
        _ = try? api.request("DELETE", "/Users/\(id)")
    }

    /// This suite's leftovers from earlier runs, more than ten minutes old.
    static func sweep(_ api: JellyfinAPI) {
        let now = Int(Date().timeIntervalSince1970)
        for user in all(api) {
            guard let name = user["Name"] as? String, name.hasPrefix(prefix),
                  let stamp = Int(name.dropFirst(prefix.count)), now - stamp > 600 else { continue }
            delete(named: name, api)
        }
    }

    /// A library's id, by its name.
    static func libraryId(named name: String, _ api: JellyfinAPI) -> String? {
        let page = (try? api.json("/Library/MediaFolders?isHidden=false")) as? [String: Any]
        let items = page?["Items"] as? [[String: Any]] ?? []
        return items.first { $0["Name"] as? String == name }?["Id"] as? String
    }

    /// Whether `name` signs in with `password`, from a device id of its own
    /// (so no other test's token goes), signing out again at once.
    static func canSignIn(_ name: String, password: String) -> Bool {
        guard let url = URL(string: QA.server + "/Users/AuthenticateByName") else { return false }
        let device = "MediaBrowser Client=\"Aquarium UI Tests\", Device=\"Password check\", DeviceId=\"aquarium-ui-tests-password-check\", Version=\"1.0\""
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(device, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["Username": name, "Pw": password])
        let done = DispatchSemaphore(value: 0)
        var status = 0
        var token: String?
        URLSession.shared.dataTask(with: req) { data, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                token = json["AccessToken"] as? String
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 20)
        if let token, let out = URL(string: QA.server + "/Sessions/Logout") {
            var logout = URLRequest(url: out)
            logout.httpMethod = "POST"
            logout.setValue(device + ", Token=\"\(token)\"", forHTTPHeaderField: "Authorization")
            let gone = DispatchSemaphore(value: 0)
            URLSession.shared.dataTask(with: logout) { _, _, _ in gone.signal() }.resume()
            _ = gone.wait(timeout: .now() + 10)
        }
        return status == 200
    }
}
