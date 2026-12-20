import AppKit

// Asks GitHub for the newest release. Settings shows it, and the background agent posts
// a notification once per new version, checking at most once a day.

enum Updates {
    static let repo = "chrishkkk/unload"
    static let page = URL(string: "https://github.com/\(repo)/releases/latest")!
    static var stateURL: URL { supportDir.appendingPathComponent("update.json") }

    /// The newest version GitHub has, like "1.0.2", or nil if it couldn't be reached.
    static func latest(timeout: TimeInterval = 10, _ done: @escaping (String?) -> Void) {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!, timeoutInterval: timeout)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Unload/\(version)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let tag = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?["tag_name"] as? String
            let v = tag.map { $0.hasPrefix("v") ? String($0.dropFirst()) : $0 }
            if let v { save(["latest": v, "checked": Date().timeIntervalSince1970]) }
            done(v)
        }.resume()
    }

    /// "1.0.10" is newer than "1.0.9".
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    static var state: [String: Any] {
        (try? Data(contentsOf: stateURL)).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
    }
    static func save(_ values: [String: Any]) {
        var s = state
        s.merge(values) { _, new in new }
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try? JSONSerialization.data(withJSONObject: s).write(to: stateURL, options: .atomic)
    }

    /// The newer version found by the last check, if there is one.
    static var available: String? {
        guard let v = state["latest"] as? String, isNewer(v, than: version) else { return nil }
        return v
    }

    /// For the background agent: at most once a day, and one notification per new version.
    static func checkInBackground(notify: @escaping (String) -> Void) -> DispatchSemaphore {
        let done = DispatchSemaphore(value: 0)
        let last = state["checked"] as? Double ?? 0
        guard Date().timeIntervalSince1970 - last > 86_400, version != "dev" else { done.signal(); return done }
        save(["checked": Date().timeIntervalSince1970])        // a failed check also waits a day
        latest(timeout: 8) { v in
            if let v, isNewer(v, than: version), state["notified"] as? String != v {
                save(["notified": v])
                notify(v)
            }
            done.signal()
        }
        return done
    }

    static func download() { NSWorkspace.shared.open(page) }

    /// The app menu's Check for Updates…
    static func checkNow() {
        latest { v in
            DispatchQueue.main.async {
                let alert = NSAlert()
                if let v, isNewer(v, than: version) {
                    alert.messageText = "Unload \(v) Is Available"
                    alert.informativeText = "You have \(version). Download the new version, then drag it into Applications to replace this one."
                    alert.addButton(withTitle: "Download")
                    alert.addButton(withTitle: "Later")
                    if alert.runModal() == .alertFirstButtonReturn { download() }
                } else {
                    alert.messageText = v == nil ? "Couldn’t Check for Updates" : "You’re Up to Date"
                    alert.informativeText = v == nil ? "GitHub couldn’t be reached. Check your internet connection and try again."
                                                     : "Unload \(version) is the newest version."
                    alert.runModal()
                }
            }
        }
    }
}

final class MenuActions: NSObject {
    static let shared = MenuActions()
    @objc func checkForUpdates(_ sender: Any?) { Updates.checkNow() }
}
