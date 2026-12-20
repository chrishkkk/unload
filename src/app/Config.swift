import Foundation

// What Unload looks for on a card, and the user's settings (config.json), checked before use.

/// Where one kind of camera keeps its clips.
struct Rule {
    var folders: [String]     // paths inside the card. "*" matches any name, case is ignored, "" is the top of the card
    var ext: [String]         // file types to copy: lower case, with the dot
    var depth = 0             // how many folders deeper to look (0 = only that folder)
    var to = "video"          // "video", "audio" or "photo": which project subfolder the files go in
    var label = ""            // how the clips are counted in the pop-up ("" = the file type)
    var proxies: [String] = []   // other folders holding each clip's low-res proxy, named like the clip (Sony SUB)
}

struct Camera: Identifiable {
    let id: String, name: String, about: String
    var isDefault = true
    let rules: [Rule]
}

enum Presets {
    static let cameras: [Camera] = [
        Camera(id: "sony", name: "Sony", about: "XAVC / XAVC S (MP4), X-OCN and XDCAM cards", rules: [
            Rule(folders: ["M4ROOT/CLIP", "PRIVATE/M4ROOT/CLIP"], ext: [".mp4"], label: "MP4",
                 proxies: ["M4ROOT/SUB", "PRIVATE/M4ROOT/SUB"]),
            Rule(folders: ["*_CINE/Clip"], ext: [".mxf"], depth: 3, label: "X-OCN"),
            Rule(folders: ["XDROOT/Clip", "PRIVATE/XDROOT/Clip"], ext: [".mxf"], label: "XDCAM"),
        ]),
        Camera(id: "canon", name: "Canon Cinema EOS", about: "XF-AVC cards from the C70, C80, C300, C400, C500", rules: [
            Rule(folders: ["CONTENTS/CLIPS*", "PRIVATE/CONTENTS/CLIPS*"], ext: [".mxf", ".mp4"]),
        ]),
        Camera(id: "dcim", name: "Mirrorless, drones and action cams",
               about: "Video in a DCIM folder: Canon, Nikon, Fujifilm, Panasonic, DJI, GoPro, Insta360", rules: [
            Rule(folders: ["DCIM"], ext: [".mp4", ".mov", ".crm", ".nev", ".insv", ".mxf"], depth: 2),
            Rule(folders: ["PRIVATE/AVCHD/BDMV/STREAM"], ext: [".mts"], label: "AVCHD"),
        ]),
        Camera(id: "blackmagic", name: "Blackmagic RAW", about: "BRAW clips from Blackmagic cameras", rules: [
            Rule(folders: [""], ext: [".braw"], depth: 2, label: "BRAW"),
        ]),
        Camera(id: "red", name: "RED", about: "R3D clips", rules: [
            Rule(folders: [""], ext: [".r3d"], depth: 2, label: "R3D"),
        ]),
        Camera(id: "photos", name: "Photos", about: "RAW, JPEG and HEIF stills from any camera: Sony, Canon, Nikon, Fujifilm, Panasonic, OM System, Leica, Hasselblad, DJI, GoPro", rules: [
            Rule(folders: ["DCIM"], ext: Array(Presets.raw) + [".jpg", ".jpeg", ".heic", ".heif", ".hif"], depth: 2, to: "photo"),
        ]),
        Camera(id: "recorder", name: "External recorders",
               about: "MOV files on the top level of a drive (Atomos, Blackmagic ProRes). Any drive like that will be offered.",
               isDefault: false, rules: [
            Rule(folders: [""], ext: [".mov"]),
        ]),
        Camera(id: "audio", name: "Audio recorders",
               about: "WAV files (Zoom, Tascam, DJI Mic, Rode). Any drive with WAV files will be offered.", isDefault: false, rules: [
            Rule(folders: [""], ext: [".wav"], depth: 2, to: "audio", label: "WAV"),
        ]),
    ]

    /// Date styles for project folder names, and their DateFormatter patterns.
    static let dateFormats: [(name: String, pattern: String)] = [
        ("YYYY-MM-DD", "yyyy-MM-dd"), ("DD-MM-YYYY", "dd-MM-yyyy"), ("MM-DD-YYYY", "MM-dd-yyyy"), ("YYYYMMDD", "yyyyMMdd"), ("none", ""),
    ]
    static func pattern(_ name: String) -> String? { dateFormats.first { $0.name == name }?.pattern }

    /// Files cameras write next to a clip, with the same name: metadata (Sony and Canon XML, DJI flight data,
    /// GoPro thumbnails, RED metadata) and low-res proxies (DJI .LRF, GoPro and Insta360 .LRV).
    static let metadata: Set<String> = [".xml", ".srt", ".thm", ".rmd", ".xmp"]

    /// Camera RAW photo formats.
    static let raw: Set<String> = [".arw", ".srf", ".sr2", ".cr2", ".cr3", ".crw", ".nef", ".nrw", ".raf", ".rw2", ".orf", ".ori",
                                   ".pef", ".dng", ".rwl", ".3fr", ".fff", ".iiq", ".gpr", ".x3f", ".srw", ".erf", ".mos"]

    /// How photos are counted in the pop-up: RAW, JPEG or HEIF.
    static func photoLabel(_ ext: String) -> String {
        raw.contains(ext) ? "RAW" : [".heic", ".heif", ".hif"].contains(ext) ? "HEIF" : "JPEG"
    }
    static let proxies: Set<String> = [".lrf", ".lrv"]
}

struct Config {
    var destination = ""                                    // every import becomes a project folder in here
    var subfolders = ["Video", "Audio", "Photos"]          // made in each new project
    var videoFolder = "Video"                               // "" puts clips straight in the project folder
    var audioFolder = "Audio"
    var photoFolder = "Photos"
    var dateFormat = "YYYY-MM-DD"                           // start of each project folder's name; "none" for no date
    var dayFolders = false                                  // put clips in a subfolder for each shoot day
    var logFolder = ""                                      // where the CSV import logs go; "" = in the project folder
    var autoImportSeconds = 60                              // import on its own if nobody answers; 0 = always wait
    var spareGB = 5.0                                       // always leave this much free on the destination
    var cameras = Presets.cameras.filter(\.isDefault).map(\.id)
    var customCameras: [Camera] = []                        // your own entries, in the same shape as Rule
    var ignoreDrives: [String] = []                         // drive names never to import from
    var backupDestination = ""                              // a second folder every clip is also copied to; "" = off
    var copyExtras = true                                   // also copy each clip's metadata files and proxies
    var resolveProject = false                              // add the clips to a DaVinci Resolve project afterwards
    var lightroom = false                                   // open the new photos in Lightroom afterwards
    var shootHours = 4                                      // a card within this many hours of the last import is offered
                                                            // the same project first; 0 = off

    /// The defaults in config.json's own shape, for the settings window.
    static var defaults: [String: Any] {
        let c = Config()
        return ["destination": c.destination, "subfolders": c.subfolders, "video_folder": c.videoFolder,
                "audio_folder": c.audioFolder, "photo_folder": c.photoFolder, "date_format": c.dateFormat, "day_folders": c.dayFolders,
                "log_folder": c.logFolder, "auto_import_seconds": c.autoImportSeconds, "spare_gb": Int(c.spareGB),
                "cameras": c.cameras, "custom_cameras": [Any](), "ignore_drives": c.ignoreDrives,
                "backup_destination": c.backupDestination, "copy_extras": c.copyExtras, "resolve_project": c.resolveProject, "lightroom": c.lightroom,
                "shoot_hours": c.shootHours]
    }

    /// The rules of every camera that's switched on.
    var rules: [Rule] {
        Presets.cameras.filter { cameras.contains($0.id) }.flatMap(\.rules) + customCameras.flatMap(\.rules)
    }

    static func load(_ url: URL, log: (String) -> Void) -> Config {
        guard let data = try? Data(contentsOf: url) else { return Config() }
        guard let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            log("config.json can't be read or isn't a settings object, using the defaults")
            return Config()
        }
        return clean(saved, log: log)
    }

    /// Settings with any bad value (say, from editing config.json by hand) replaced by the default,
    /// so a typo can never stop an import or send files somewhere unexpected.
    static func clean(_ saved: [String: Any], log: (String) -> Void) -> Config {
        var c = Config()
        for (key, value) in saved.sorted(by: { $0.key < $1.key }) {
            var ok = true
            switch key {
            case "destination": if let v = value as? String { c.destination = v } else { ok = false }
            case "subfolders":
                if let v = value as? [String], v.allSatisfy(safeFolder) { c.subfolders = v } else { ok = false }
            case "video_folder":
                if let v = value as? String, v.isEmpty || safeFolder(v) { c.videoFolder = v } else { ok = false }
            case "audio_folder":
                if let v = value as? String, v.isEmpty || safeFolder(v) { c.audioFolder = v } else { ok = false }
            case "photo_folder":
                if let v = value as? String, v.isEmpty || safeFolder(v) { c.photoFolder = v } else { ok = false }
            case "lightroom": if isBool(value) { c.lightroom = (value as! NSNumber).boolValue } else { ok = false }
            case "date_format":
                if let v = value as? String, Presets.pattern(v) != nil { c.dateFormat = v } else { ok = false }
            case "day_folders": if isBool(value) { c.dayFolders = (value as! NSNumber).boolValue } else { ok = false }
            case "log_folder": if let v = value as? String { c.logFolder = v } else { ok = false }
            case "auto_import_seconds":
                if let v = number(value), v == v.rounded(), v <= 86_400 { c.autoImportSeconds = Int(v) } else { ok = false }
            case "spare_gb": if let v = number(value) { c.spareGB = v } else { ok = false }
            case "cameras": if let v = value as? [String] { c.cameras = v } else { ok = false }
            case "ignore_drives": if let v = value as? [String] { c.ignoreDrives = v } else { ok = false }
            case "backup_destination": if let v = value as? String { c.backupDestination = v } else { ok = false }
            case "copy_extras": if isBool(value) { c.copyExtras = (value as! NSNumber).boolValue } else { ok = false }
            case "resolve_project": if isBool(value) { c.resolveProject = (value as! NSNumber).boolValue } else { ok = false }
            case "shoot_hours":
                if let v = number(value), v == v.rounded(), v <= 168 { c.shootHours = Int(v) } else { ok = false }
            case "custom_cameras":
                guard let list = value as? [Any] else { ok = false; break }
                let parsed = list.map(customCamera)
                if parsed.contains(where: { $0 == nil }) {
                    log("config.json: some custom_cameras entries aren't valid and were skipped")
                }
                c.customCameras = parsed.compactMap { $0 }.filter { !$0.rules.isEmpty }
            default: continue
            }
            if !ok { log("config.json: \(key) = \(json(value)) isn't valid, using the default") }
        }
        return c
    }

    /// One entry of custom_cameras, or nil if it isn't valid. A switched-off entry comes back with no rules.
    static func customCamera(_ value: Any) -> Camera? {
        guard let d = value as? [String: Any], let list = d["rules"] as? [Any] else { return nil }
        var rules: [Rule] = []
        for item in list {
            guard let r = item as? [String: Any],
                  let folders = r["folders"] as? [String],
                  let ext = r["ext"] as? [String], !ext.isEmpty, ext.allSatisfy({ !$0.isEmpty }) else { return nil }
            var rule = Rule(folders: folders, ext: ext.map { e in (e.hasPrefix(".") ? e : "." + e).lowercased() })
            if let v = r["depth"] {
                guard let n = number(v), n == n.rounded(), n <= 10 else { return nil }
                rule.depth = Int(n)
            }
            if let v = r["to"] {
                guard let to = v as? String, ["video", "audio", "photo"].contains(to) else { return nil }
                rule.to = to
            }
            if let v = r["label"] {
                guard let label = v as? String else { return nil }
                rule.label = label
            }
            if let v = r["proxies"] {
                guard let proxies = v as? [String] else { return nil }
                rule.proxies = proxies
            }
            rules.append(rule)
        }
        let enabled = d["enabled"].map { isBool($0) ? ($0 as! NSNumber).boolValue : true } ?? true
        return Camera(id: "custom", name: d["name"] as? String ?? "Custom", about: "", rules: enabled ? rules : [])
    }
}

/// A folder inside the project: relative, and never climbing out of it with "..".
func safeFolder(_ name: String) -> Bool {
    !name.hasPrefix("/") && name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !["", ".", ".."].contains($0) }
}

private func isBool(_ v: Any) -> Bool {
    guard let n = v as? NSNumber else { return false }
    return CFGetTypeID(n) == CFBooleanGetTypeID()
}

private func number(_ v: Any) -> Double? {
    guard let n = v as? NSNumber, !isBool(v), n.doubleValue.isFinite, n.doubleValue >= 0 else { return nil }
    return n.doubleValue
}

private func json(_ v: Any) -> String {
    (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed])).flatMap { String(data: $0, encoding: .utf8) } ?? "\(v)"
}
