import AppKit

// Adds imported clips to a DaVinci Resolve project, using the Lua script runner (fuscript) that comes with
// Resolve, so nothing else needs installing. Resolve must allow it: Preferences > System > General >
// External scripting using: Local.

enum Resolve {
    static let bundleIDs = ["com.blackmagic-design.DaVinciResolve", "com.blackmagic-design.DaVinciResolveLite"]

    static var app: URL? {
        for id in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        let standard = URL(fileURLWithPath: "/Applications/DaVinci Resolve/DaVinci Resolve.app")
        return FileManager.default.fileExists(atPath: standard.path) ? standard : nil
    }

    static var fuscript: String? {
        guard let path = app?.appendingPathComponent("Contents/Libraries/Fusion/fuscript").path,
              FileManager.default.isExecutableFile(atPath: path) else { return nil }
        return path
    }

    static var installed: Bool { fuscript != nil }

    static var running: Bool {
        NSWorkspace.shared.runningApplications.contains { bundleIDs.contains($0.bundleIdentifier ?? "") }
    }

    /// One clip to add: the bins it goes in (e.g. ["Video", "2026-12-18"]), and its proxy if there is one.
    struct Item { let bins: [String], path: String, proxy: String? }

    /// Adds the clips to the Resolve project with this name, making it if needed. Clips already in the project
    /// are left alone. Returns how many were added.
    static func add(project: String, items: [Item], log: (String) -> Void) throws -> Int {
        guard let fuscript else { throw ImportProblem(message: "DaVinci Resolve isn’t installed.") }
        let script = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("unload-\(UUID().uuidString).lua")
        try Data(lua(project: project, items: items).utf8).write(to: script)
        defer { try? FileManager.default.removeItem(at: script) }

        if !running, let app {
            log("starting DaVinci Resolve")
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
        // Resolve takes a while to start: keep trying to connect for up to two minutes
        let deadline = Date().addingTimeInterval(120)
        while true {
            let out = run(fuscript, ["-l", "lua", script.path], timeout: 600)
            if let n = out.firstMatch(of: #/UNLOAD:ok:(\d+)/#).flatMap({ Int($0.1) }) { return n }
            if out.contains("UNLOAD:noproject") {
                throw ImportProblem(message: "DaVinci Resolve couldn’t open or create the project “\(project)”.")
            }
            if Date() > deadline || !running {
                throw ImportProblem(message: "Couldn’t connect to DaVinci Resolve. In Resolve, open Preferences → System → General "
                                    + "and set “External scripting using” to Local.")
            }
            Thread.sleep(forTimeInterval: 3)
        }
    }

    private static func run(_ exe: String, _ args: [String], timeout: TimeInterval) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = out
        p.standardError = out
        guard (try? p.run()) != nil else { return "" }
        var data = Data()
        let reader = Thread { data = out.fileHandleForReading.readDataToEndOfFile() }
        reader.start()
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if p.isRunning { p.terminate() }
        p.waitUntilExit()
        while !reader.isFinished { Thread.sleep(forTimeInterval: 0.05) }
        return String(decoding: data, as: UTF8.self)
    }

    /// A Lua string literal for any text.
    static func quote(_ s: String) -> String {
        var out: [UInt8] = [0x22]
        for b in s.utf8 {
            switch b {
            case 0x22, 0x5C: out += [0x5C, b]                           // \" and \\
            case 0..<0x20, 0x7F: out += Array(String(format: "\\%03d", b).utf8)   // control characters as \ddd
            default: out.append(b)                                      // everything else, UTF-8 as it is
            }
        }
        out.append(0x22)
        return String(decoding: out, as: UTF8.self)
    }

    static func lua(project: String, items: [Item]) -> String {
        let list = items.map { i in
            "{bins = {\(i.bins.map(quote).joined(separator: ", "))}, path = \(quote(i.path)), proxy = \(i.proxy.map(quote) ?? "nil")}"
        }.joined(separator: ",\n  ")
        return """
        local name = \(quote(project))
        local items = {
          \(list)
        }
        local resolve = bmd.scriptapp("Resolve")
        if not resolve then print("UNLOAD:noconnect") return end
        local pm = resolve:GetProjectManager()
        local current = pm:GetCurrentProject()
        if not (current and current:GetName() == name) then
          -- save the open project first; an unsaved "Untitled Project" would ask for a name, so it's left as it is
          if current and current:GetName() ~= "Untitled Project" then pm:SaveProject() end
          if not (pm:LoadProject(name) or pm:CreateProject(name)) then print("UNLOAD:noproject") return end
        end
        local mp = pm:GetCurrentProject():GetMediaPool()
        local root = mp:GetRootFolder()
        local have = {}
        local function walk(folder)
          for _, clip in ipairs(folder:GetClipList() or {}) do
            local path = clip:GetClipProperty("File Path")
            if path then have[path] = true end
          end
          for _, sub in ipairs(folder:GetSubFolderList() or {}) do walk(sub) end
        end
        walk(root)
        local function bin(parent, binName)
          for _, sub in ipairs(parent:GetSubFolderList() or {}) do
            if sub:GetName() == binName then return sub end
          end
          return mp:AddSubFolder(parent, binName)
        end
        local added = 0
        for _, item in ipairs(items) do
          if not have[item.path] then
            local folder = root
            for _, b in ipairs(item.bins) do folder = bin(folder, b) or folder end
            mp:SetCurrentFolder(folder)
            local made = mp:ImportMedia({item.path})
            local clip = made and made[1]
            if clip then
              added = added + 1
              if item.proxy then clip:LinkProxyMedia(item.proxy) end
            end
          end
        end
        mp:SetCurrentFolder(root)
        pm:SaveProject()
        print("UNLOAD:ok:" .. added)
        """
    }
}
