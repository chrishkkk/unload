import Foundation

enum Agent {
    static let label = "com.chrishkkk.unload.agent"
    static var plist: URL { home.appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    static var exe: String { Bundle.main.executablePath! }
    /// On, and pointing at a copy of the app that still exists.
    static var installed: Bool {
        guard let app = (NSDictionary(contentsOf: plist)?["ProgramArguments"] as? [String])?.first else { return false }
        return FileManager.default.isExecutableFile(atPath: app)
    }
    @discardableResult static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
    static func install() throws {
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        let d: NSDictionary = [
            "Label": label,
            "ProgramArguments": [exe, "--watch"],
            "StartOnMount": true,                 // runs whenever any drive is connected
            "RunAtLoad": true,                    // and at login, for a card that's already in
            "AssociatedBundleIdentifiers": Bundle.main.bundleIdentifier ?? "com.chrishkkk.unload",
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
            "StandardOutPath": logFile.path,
            "StandardErrorPath": logFile.path,
        ]
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try d.write(to: plist)
        if launchctl(["bootstrap", "gui/\(getuid())", plist.path]) != 0 {
            throw NSError(domain: "Unload", code: 1, userInfo: [NSLocalizedDescriptionKey: "macOS didn’t accept the background agent."])
        }
    }
    /// After the app is moved, the agent may point at an app that's gone: point it here.
    static func repairIfMoved() {
        guard let target = (NSDictionary(contentsOf: plist)?["ProgramArguments"] as? [String])?.first,
              target != exe, !exe.contains("/AppTranslocation/"), !exe.hasPrefix("/Volumes/"),
              !FileManager.default.isExecutableFile(atPath: target) else { return }
        try? install()
    }

    static func remove() {
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(at: plist)
    }
}
