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

func pretty(_ path: String) -> String {
    path.hasPrefix(home.path) ? "~" + path.dropFirst(home.path.count) : path
}

/// Quits the app when its only window closes.
final class Closer: NSObject, NSWindowDelegate {
    func windowWillClose(_ n: Notification) { NSApp.terminate(nil) }
}
