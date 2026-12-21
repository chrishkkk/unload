import AppKit

// Paths and small helpers used across the app.

let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
let home = FileManager.default.homeDirectoryForCurrentUser
let supportDir: URL = {
    if let dir = ProcessInfo.processInfo.environment["UNLOAD_SUPPORT"] { return URL(fileURLWithPath: dir) }
    return home.appendingPathComponent("Library/Application Support/Unload")
}()
let logFile = home.appendingPathComponent("Library/Logs/Unload.log")

func makeMenu(withAppMenu: Bool) {
    let menu = NSMenu()
    let appItem = NSMenuItem(), appMenu = NSMenu()
    if withAppMenu {
        let check = appMenu.addItem(withTitle: "Check for Updates…", action: #selector(MenuActions.checkForUpdates(_:)), keyEquivalent: "")
        check.target = MenuActions.shared
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Unload", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
    appItem.submenu = appMenu
    menu.addItem(appItem)
    let item = NSMenuItem(), edit = NSMenu(title: "Edit")    // gives text fields cut, copy and paste
    for (t, a, k) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
        edit.addItem(withTitle: t, action: Selector(a), keyEquivalent: k)
    }
    item.submenu = edit; menu.addItem(item)
    NSApp.mainMenu = menu
}

/// A project folder's name as people say it: "2026-12-18_Lakeside-Wedding" is "Lakeside Wedding" from "Dec 18".
/// A name that doesn't start with a date is left alone. Dates that could be read two ways stay as they're written.
func spoken(_ folder: String) -> (title: String, date: String?) {
    guard let m = folder.wholeMatch(of: #/(\d{4}-\d\d-\d\d|\d\d-\d\d-\d{4}|\d{8})_(.+)/#) else { return (folder, nil) }
    let written = String(m.1), title = m.2.replacingOccurrences(of: "-", with: " ")
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.isLenient = false
    f.dateFormat = written.count == 8 ? "yyyyMMdd" : "yyyy-MM-dd"
    guard written.count == 8 || written.prefix(4).allSatisfy(\.isNumber), let day = f.date(from: written) else { return (title, written) }
    f.locale = .current
    f.setLocalizedDateFormatFromTemplate(Calendar.current.isDate(day, equalTo: Date(), toGranularity: .year) ? "MMMd" : "yMMMd")
    return (title, f.string(from: day))
}

func pretty(_ path: String) -> String {
    path.hasPrefix(home.path) ? "~" + path.dropFirst(home.path.count) : path
}

/// Quits the app when its only window closes.
final class Closer: NSObject, NSWindowDelegate {
    func windowWillClose(_ n: Notification) { NSApp.terminate(nil) }
}
