import AppKit
import SwiftUI

// The settings model: reads and writes config.json, which the importer reads on every run.

/// A folder made in each new project. Its kind says which media goes in it.
struct Folder: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case video, audio, photo
        var id: String { rawValue }
        var title: String { ["video": "Video", "audio": "Audio", "photo": "Photos"][rawValue]! }
        var key: String { rawValue + "_folder" }
    }
    let id = UUID()
    var name: String
    var kind: Kind? = nil
}

final class Settings: ObservableObject {
    /// Today's date in the chosen style, like "2026-12-20", or "" for no date.
    static func date(_ format: String) -> String {
        guard let df = Presets.pattern(format), !df.isEmpty else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = df
        return f.string(from: Date())
    }
    /// A project folder's name in the chosen style: "2026-12-20_My-Project".
    static func example(_ format: String) -> String {
        let d = date(format)
        return d.isEmpty ? "My-Project" : d + "_My-Project"
    }
    /// The style itself, for the menu: "YYYY-MM-DD_My-Project".
    static func pattern(_ format: String) -> String { format == "none" ? "My-Project" : format + "_My-Project" }
    static func dayExample(_ format: String) -> String { date(format == "none" ? "YYYY-MM-DD" : format) }
    static let dateFormats = Presets.dateFormats.map(\.name)
    static let waitChoices = [(30, "Import after 30 seconds"), (60, "Import after 1 minute"),
                              (120, "Import after 2 minutes"), (0, "Keep waiting")]
    var configURL: URL { supportDir.appendingPathComponent("config.json") }
    var raw: [String: Any] = [:]
    var loading = true
    var observers: [NSObjectProtocol] = []
    let cameras = Presets.cameras
    @Published var problem: String?
    @Published var agentOn = Agent.installed
    @Published var agentError: String?

    @Published var destination = "" { didSet { save() } }
    @Published var folders: [Folder] = [] { didSet { save() } }
    @Published var dateFormat = "YYYY-MM-DD" { didSet { save() } }
    @Published var dayFolders = false { didSet { save() } }
    @Published var logFolder = "" { didSet { save() } }
    @Published var autoSeconds = 60 { didSet { save() } }
    @Published var spareGB = 5 { didSet { save() } }
    @Published var enabled = Set<String>() { didSet { save() } }
    @Published var backup = "" { didSet { save() } }
    @Published var copyExtras = true { didSet { save() } }
    @Published var resolveProject = false { didSet { save() } }
    @Published var lightroom = false { didSet { save() } }
    let lightroomName = Lightroom.installed ? Lightroom.name : nil
    @Published var shootHours = 4 { didSet { save() } }
    @Published var update = Updates.available             // a newer version on GitHub
    static let shootChoices = [(4, "4 hours"), (8, "8 hours"), (12, "12 hours"), (24, "24 hours"), (0, "Never")]
    let resolveInstalled = Resolve.installed

    init() {
        load()
        Updates.latest { v in
            DispatchQueue.main.async { self.update = v.flatMap { Updates.isNewer($0, than: version) ? $0 : nil } }
        }
        // keep "is the drive connected?" up to date, and pick up config.json edited by hand
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.objectWillChange.send() })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.modified != self.fileDate else { return }
            self.load()
        })
    }

    let defaults = Config.defaults
    var modified: Date?
    var fileDate: Date? { (try? FileManager.default.attributesOfItem(atPath: configURL.path))?[.modificationDate] as? Date }

    func load() {
        loading = true
        raw = defaults
        if let data = try? Data(contentsOf: configURL), let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            raw.merge(saved) { _, new in new }
        }
        destination = raw["destination"] as? String ?? ""
        var list = (raw["subfolders"] as? [String] ?? []).map { Folder(name: $0) }
        for kind in Folder.Kind.allCases {
            guard let name = raw[kind.key] as? String, !name.isEmpty else { continue }
            if let i = list.firstIndex(where: { $0.name == name }) { list[i].kind = kind }
            else { list.append(Folder(name: name, kind: kind)) }      // the importer makes it anyway: show it
        }
        folders = list
        dateFormat = raw["date_format"] as? String ?? "YYYY-MM-DD"
        dayFolders = raw["day_folders"] as? Bool ?? false
        logFolder = raw["log_folder"] as? String ?? ""
        autoSeconds = raw["auto_import_seconds"] as? Int ?? 60
        spareGB = raw["spare_gb"] as? Int ?? 5
        enabled = Set(raw["cameras"] as? [String] ?? [])
        backup = raw["backup_destination"] as? String ?? ""
        copyExtras = raw["copy_extras"] as? Bool ?? true
        resolveProject = raw["resolve_project"] as? Bool ?? false
        lightroom = raw["lightroom"] as? Bool ?? false
        shootHours = raw["shoot_hours"] as? Int ?? 4
        modified = fileDate
        loading = false
    }

    static func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }
    func folder(_ kind: Folder.Kind) -> Folder? { folders.first { $0.kind == kind } }

    /// Tags a folder; the kind's old folder loses it, as each kind goes in one folder.
    func setKind(_ kind: Folder.Kind?, for id: UUID) {
        var list = folders
        for i in list.indices {
            if list[i].id == id { list[i].kind = kind } else if kind != nil && list[i].kind == kind { list[i].kind = nil }
        }
        folders = list
    }

    /// Moves folders; names numbered like "01_Video" are numbered again in their new order.
    func move(_ from: IndexSet, _ to: Int) {
        var list = folders
        list.move(fromOffsets: from, toOffset: to)
        if list.allSatisfy({ $0.name.wholeMatch(of: #/\d{2}_.+/#) != nil }) && !list.isEmpty {
            for i in list.indices { list[i].name = String(format: "%02d", i + 1) + list[i].name.dropFirst(2) }
        }
        folders = list
    }

    func save() {
        guard !loading else { return }
        raw["destination"] = destination
        var seen = Set<String>()
        raw["subfolders"] = folders.map { Settings.clean($0.name) }.filter { safeFolder($0) && seen.insert($0).inserted }
        for kind in Folder.Kind.allCases {
            let f = folder(kind)
            let n = f.map { Settings.clean($0.name) } ?? ""
            if f == nil || safeFolder(n) { raw[kind.key] = n }    // keep the last good name while a folder is renamed
        }
        raw["date_format"] = dateFormat
        raw["day_folders"] = dayFolders
        raw["log_folder"] = logFolder
        raw["auto_import_seconds"] = autoSeconds
        raw["spare_gb"] = spareGB
        raw["cameras"] = cameras.map(\.id).filter(enabled.contains)
        raw["backup_destination"] = backup
        raw["copy_extras"] = copyExtras
        raw["resolve_project"] = resolveProject
        raw["lightroom"] = lightroom
        raw["shoot_hours"] = shootHours
        do {
            try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]).write(to: configURL, options: .atomic)
            modified = fileDate
        } catch {
            problem = "Your settings couldn’t be saved. \(error.localizedDescription)"
        }
    }

    func removeFolder(_ id: UUID) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        move(IndexSet(integer: i), folders.count)     // to the end, numbering the rest again
        folders.removeLast()
    }
    /// Every folder is numbered like "01_Video".
    var numbered: Bool { folders.allSatisfy { $0.name.wholeMatch(of: #/\d{2}_.+/#) != nil } }

    func camera(_ id: String) -> Binding<Bool> {
        Binding(get: { self.enabled.contains(id) },
                set: { on in if on { self.enabled.insert(id) } else { self.enabled.remove(id) } })
    }

    var camerasSummary: String {
        let names = cameras.filter { enabled.contains($0.id) }.map(\.name)
        switch names.count {
        case 0: return "None"
        case 1, 2: return names.joined(separator: " and ")
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }

    var autoStart: Binding<Bool> {
        Binding(get: { self.agentOn }, set: { on in
            self.agentError = nil
            if on {
                do { try Agent.install() } catch { self.agentError = error.localizedDescription }
            } else {
                Agent.remove()
            }
            self.agentOn = Agent.installed
        })
    }

    // Where the projects go, in words
    struct Place { let title: String, detail: String, warning: Bool, icon: NSImage }
    var place: Place { place(of: destination) }
    var backupPlace: Place { place(of: backup, waiting: "Unload will remind you to back up until it is.") }

    func place(of destination: String, waiting: String = "Imports wait until it is.") -> Place {
        let folderIcon = NSWorkspace.shared.icon(for: .folder)
        if destination.isEmpty {
            return Place(title: "No folder chosen", detail: "Choose where your projects should go.", warning: true, icon: folderIcon)
        }
        let url = URL(fileURLWithPath: destination)
        let parts = url.pathComponents       // ["/", "Volumes", "External SSD", ...]
        if parts.count > 2 && parts[1] == "Volumes" {
            let drive = URL(fileURLWithPath: "/Volumes/\(parts[2])")
            if (try? drive.resourceValues(forKeys: [.isVolumeKey]))?.isVolume != true {
                return Place(title: url.lastPathComponent, detail: "“\(parts[2])” isn’t connected. \(waiting)",
                             warning: true, icon: folderIcon)
            }
        }
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path) && probe.path != "/" { probe.deleteLastPathComponent() }
        let v = try? probe.resourceValues(forKeys: [.volumeNameKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let free = v?.volumeAvailableCapacityForImportantUsage ?? Int64(v?.volumeAvailableCapacity ?? 0)
        let space = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        let icon = FileManager.default.fileExists(atPath: destination) ? NSWorkspace.shared.icon(forFile: destination) : folderIcon
        return Place(title: url.lastPathComponent, detail: "On “\(v?.volumeName ?? "your Mac")” · \(space) available", warning: false, icon: icon)
    }

    func pickFolder(_ current: String, message: String) -> String? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = "Choose"; p.message = message
        if !current.isEmpty { p.directoryURL = URL(fileURLWithPath: current) }
        return p.runModal() == .OK ? p.url?.path : nil
    }

    /// The backup switch: turning it on asks for the folder; cancelling leaves it off.
    var backupOn: Binding<Bool> {
        Binding(get: { !self.backup.isEmpty }, set: { on in
            if on { self.chooseBackup() } else { self.backup = "" }
        })
    }

    func chooseBackup() {
        guard let p = pickFolder(backup, message: "Choose a folder on a second drive. Every clip is copied there too, in the same project folders.") else { return }
        let main = URL(fileURLWithPath: destination).standardizedFileURL.path
        if !destination.isEmpty && (p == main || p.hasPrefix(main + "/") || main.hasPrefix(p + "/")) {
            problem = "Choose a backup folder outside your projects folder, ideally on a different drive."
            return
        }
        problem = nil
        backup = p
    }

    func chooseDestination() {
        if let p = pickFolder(destination, message: "Choose the folder your project folders should go in. It can be on an external drive.") {
            destination = p
        }
    }
}
