import CryptoKit
import Foundation

// The importer (--watch): started by macOS whenever a drive is connected. It finds cards with clips,
// asks which project they belong to, copies and checks every clip, and files it into the project folder.
// It only ever READS the card: it never deletes, formats or overwrites anything.
//
// Test hooks (environment): UNLOAD_SUPPORT (settings folder), UNLOAD_VOLUMES (where drives are
// found), UNLOAD_ANSWER (answer the question without a window; "SKIP" skips the card), UNLOAD_WINDOW
// (a program to run in place of the window).

func logLine(_ parts: Any...) {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    print(([f.string(from: Date())] + parts.map { "\($0)" }).joined(separator: " "))
    fflush(stdout)
}

private let env = ProcessInfo.processInfo.environment
private let volumesDir = env["UNLOAD_VOLUMES"] ?? "/Volumes"
private let testAnswer = env["UNLOAD_ANSWER"]
private let skipDirs: Set<String> = ["system volume information", "$recycle.bin"]

struct Clip {
    let label: String, to: String, name: String, path: String, size: Int64, mtime: Date
    var proxyFolders: [String] = []     // the rule's proxy folders, searched only when extras are copied
}

/// A file that belongs with a clip: its metadata, or its low-res proxy.
struct Extra {
    let path: String, name: String, size: Int64, proxy: Bool
}

/// A clip on the destination (lower-case name, size), or a drive (device, inode).
struct Key: Hashable { let name: String, size: Int64 }

/// What the last look at a destination found, folder by folder, saved in the settings folder (scans/).
/// A folder's stamp (inode and time changed) moves whenever a file in it is added, removed or renamed,
/// so a folder with the same stamp isn't read again; its subfolders are still looked at.
struct ScanIndex: Codable {
    struct Folder: Codable {
        var stamp: [Int64]
        var subdirs: [String]
        var clips: [String: Int64]          // name -> size
    }
    var root: String
    var exts: [String]                      // what counted as a clip; a different camera choice reads everything again
    var folders: [String: Folder]           // by path
}

// MARK: - the window

/// The Unload window, run as a separate process (this app with --ui) that talks in JSON lines.
/// If it cannot be shown or crashes, the import carries on without it.
final class Window {
    private static var open: [Process] = []
    private let stopped = Locked(false)
    private let replies = NSCondition()
    private var queue: [[String: Any]] = []
    private var process: Process?
    private var input: FileHandle?

    var stop: Bool { stopped.get() }
    /// Each import starts afresh: pressing Stop on one card mustn't stop the next.
    func clearStop() { stopped.set(false) }
    /// Cards whose Try Again was pressed since the last call.
    private static let retried = Locked<[String]>([])
    static var retryWaiting: Bool { !retried.get().isEmpty }
    static func takeRetries() -> [String] { let r = retried.get(); if !r.isEmpty { retried.set([]) }; return r }

    init() {
        guard testAnswer == nil, let exe = Bundle.main.executablePath else { return }
        let p = Process(), toWindow = Pipe(), fromWindow = Pipe()
        p.executableURL = URL(fileURLWithPath: env["UNLOAD_WINDOW"] ?? exe)
        p.arguments = ["--ui"]
        p.standardInput = toWindow
        p.standardOutput = fromWindow
        do { try p.run() } catch { logLine("window could not be opened", error); return }
        process = p
        input = toWindow.fileHandleForWriting
        Window.open.append(p)
        let output = fromWindow.fileHandleForReading
        Thread.detachNewThread { [self] in listen(output) }
    }

    private func listen(_ h: FileHandle) {
        var buffer = Data()
        while case let data = h.availableData, !data.isEmpty {
            buffer.append(data)
            while let i = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<i]
                buffer.removeSubrange(buffer.startIndex...i)
                guard let r = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
                switch r["action"] as? String {
                case "stop": stopped.set(true)
                case "retry": Window.retried.set(Window.retried.get() + [r["value"] as? String ?? ""])
                default: put(r)
                }
            }
        }
        put(["action": "closed"])
    }

    private func put(_ r: [String: Any]) {
        replies.lock(); queue.append(r); replies.signal(); replies.unlock()
    }

    func reply() -> [String: Any] {
        replies.lock(); defer { replies.unlock() }
        while queue.isEmpty { replies.wait() }
        return queue.removeFirst()
    }

    var alive: Bool { process?.isRunning ?? false }

    @discardableResult func send(_ message: [String: Any]) -> Bool {
        guard alive, let input,
              let data = try? JSONSerialization.data(withJSONObject: message) else { return false }
        do { try input.write(contentsOf: data + Data("\n".utf8)); return true } catch { return false }
    }

    static var anyOpen: Bool {
        open.removeAll { !$0.isRunning }
        return !open.isEmpty
    }

    static func closeAll() { open.forEach { $0.terminate() } }
}

// MARK: - small helpers

func count(_ n: Int, _ word: String = "clip") -> String { "\(n) \(word)" + (n == 1 ? "" : "s") }

func gb(_ n: Int64) -> String {
    n >= 1_000_000_000 ? String(format: "%.1f GB", Double(n) / 1e9) :
        n >= 10_000_000 ? String(format: "%.0f MB", Double(n) / 1e6) : String(format: "%.1f MB", Double(n) / 1e6)
}

private func total(_ clips: [Clip]) -> Int64 { clips.reduce(0) { $0 + $1.size } }

/// "8 clips and 240 photos", "1 clip", "12 photos".
func things(_ clips: [Clip]) -> String {
    let photos = clips.filter { $0.to == "photo" }.count, others = clips.count - photos
    let parts = (others > 0 || photos == 0 ? [count(others)] : []) + (photos > 0 ? [count(photos, "photo")] : [])
    return parts.joined(separator: " and ")
}
private func firstDay(_ clips: [Clip]) -> Date { clips.map(\.mtime).min() ?? Date() }
private func basename(_ p: String) -> String { (p as NSString).lastPathComponent }
private func dirname(_ p: String) -> String { (p as NSString).deletingLastPathComponent }
private func stem(_ name: String) -> String { (name as NSString).deletingPathExtension }
private func join(_ a: String, _ b: String) -> String { b.isEmpty ? a : (a as NSString).appendingPathComponent(b) }
private func expand(_ p: String) -> String { (p as NSString).expandingTildeInPath }

private func isDir(_ p: String) -> Bool {
    var d: ObjCBool = false
    return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
}
private func exists(_ p: String) -> Bool { FileManager.default.fileExists(atPath: p) }

/// The entries of a folder, without following links. Throws if it can't be read.
private func entries(_ dir: String) throws -> [(name: String, path: String, mode: mode_t)] {
    guard let d = opendir(dir) else { throw SystemError() }
    defer { closedir(d) }
    var out: [(String, String, mode_t)] = []
    while let e = readdir(d) {
        let name = withUnsafeBytes(of: e.pointee.d_name) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        if name == "." || name == ".." { continue }
        let path = join(dir, name)
        var st = stat()
        guard lstat(path, &st) == 0 else { continue }
        out.append((name, path, st.st_mode & S_IFMT))
    }
    return out
}

private func subdirs(_ path: String) -> [String] {
    ((try? entries(path)) ?? []).filter { $0.mode == S_IFDIR && !$0.name.hasPrefix(".") }.map(\.path).sorted()
}

/// Where a path really is, following links, also for the part that doesn't exist yet.
private func realPath(_ p: String) -> String {
    if let r = realpath(p, nil) { defer { free(r) }; return String(cString: r) }
    let parent = (p as NSString).deletingLastPathComponent
    return parent == p || parent.isEmpty ? p : join(realPath(parent), basename(p))
}

private func isMount(_ p: String) -> Bool {
    var a = stat(), b = stat()
    guard lstat(p, &a) == 0, a.st_mode & S_IFMT == S_IFDIR, lstat(join(p, ".."), &b) == 0 else { return false }
    return a.st_dev != b.st_dev || a.st_ino == b.st_ino
}

/// The drive a path is on, like /Volumes/SSD, or nil for the Mac's own disk.
private func volumeOf(_ path: String) -> String? {
    let root = volumesDir.hasSuffix("/") ? volumesDir : volumesDir + "/"
    guard path.hasPrefix(root), let name = path.dropFirst(root.count).split(separator: "/").first else { return nil }
    return root + name
}

private func ext(_ name: String) -> String {
    let e = (name as NSString).pathExtension
    return e.isEmpty ? "" : "." + e.lowercased()
}

/// How a clip is recognised on the destination: its name and size, also when it was saved as NAME_2.
func keys(_ name: String, _ size: Int64) -> [Key] {
    let n = name.lowercased()
    var out = [Key(name: n, size: size)]
    if let m = n.wholeMatch(of: #/(.*)_([2-9]|[1-9]\d)(\.\w+)/#) {
        out.append(Key(name: String(m.1) + String(m.3), size: size))
    }
    return out
}

// MARK: - the importer

final class Importer {
    let config: Config
    let dest: String
    let backup: String                    // "" when backing up is off
    let rules: [Rule]
    let exts: Set<String>
    var known: [Key: Bool] = [:]          // drive identity -> whether it holds clips, so other drives are only searched once
    var blocked = Set<String>()

    init(config: Config) {
        self.config = config
        dest = expand(config.destination)
        let b = expand(config.backupDestination)
        backup = b.isEmpty || realPath(b) == realPath(dest) ? "" : b
        rules = config.rules
        exts = Set(rules.flatMap(\.ext))
    }

    // MARK: messages

    /// One window for the whole session: each card's question and result appear in it in turn, and finished
    /// cards stay listed at the top. A new one opens if it was closed.
    var session: Window?
    func sessionWindow() -> Window {
        if let s = session, s.alive { return s }
        let w = Window()
        session = w
        return w
    }

    /// Results always get shown, in a new window if the first one has gone.
    /// card: the card's path, so the window can offer to eject it. short: the result in a few words, for the
    /// finished-cards list.
    /// next: what to do about a problem, shown under the list of files.
    func showResult(_ ok: Bool, _ title: String, _ detail: String, failed: [(String, String)] = [], next: String? = nil,
                    folder: String? = nil, window: Window? = nil, card: String? = nil, short: String? = nil) {
        logLine("RESULT:", ok ? "OK" : "PROBLEM", title, "|", detail, next ?? "", "|", failed.map { "\($0.0): \($0.1)" })
        let message: [String: Any] = ["type": "finish", "ok": ok, "title": title, "detail": detail,
                                      "folder": folder ?? NSNull(), "eject": card ?? NSNull(),
                                      "card": card.map(basename) ?? NSNull(), "short": short ?? title, "next": next ?? NSNull(),
                                      "failed": failed.map { ["name": $0.0, "reason": $0.1] }]
        if !(window?.send(message) ?? false) { sessionWindow().send(message) }
    }

    func notify(_ title: String, _ text: String) {
        logLine("NOTE:", title, "|", text)
        guard testAnswer == nil, let exe = Bundle.main.executablePath else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["--notify", title, text]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        var shown = false
        if (try? p.run()) != nil {
            let deadline = Date().addingTimeInterval(60)
            while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
            if p.isRunning { p.terminate() } else { shown = p.terminationStatus == 0 }
        }
        if !shown { showResult(true, title, text) }       // notifications are off: use the window instead
    }

    // MARK: destination

    var destName: String { volumeOf(dest).map { "“\(basename($0))”" } ?? "your destination folder" }
    var destTitle: String { destName.prefix(1).uppercased() + destName.dropFirst() }
    var backupName: String { "“\(basename(volumeOf(backup) ?? backup))”" }

    /// True when the folder can be used, false while its drive is disconnected.
    func ready(_ folder: String) throws -> Bool {
        if isDir(folder) { return true }
        if let v = volumeOf(folder), !isMount(v) { return false }    // never create it on the Mac's own disk by mistake
        try makeDirs(folder)
        return true
    }

    /// The drive the projects (or their backup) go to is never treated as a card.
    func isDestinationDrive(_ vol: String) -> Bool {
        let v = realPath(vol)
        let prefix = v.hasSuffix("/") ? v : v + "/"
        return [dest, backup].contains { !$0.isEmpty && (realPath($0) + "/").hasPrefix(prefix) }
    }

    func dateText(_ date: Date, fallback: Bool = true) -> String {
        var pattern = Presets.pattern(config.dateFormat) ?? ""
        if pattern.isEmpty && fallback { pattern = "yyyy-MM-dd" }
        guard !pattern.isEmpty else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f.string(from: date)
    }

    /// "dji mic 3" -> "2026-11-11_Dji-Mic-3", using the first shoot day and the chosen date style.
    func folderName(_ topic: String, _ clips: [Clip]) -> String? {
        let cleaned = topic.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        let words = cleaned.matches(of: #/[\w.]+/#).map { String($0.output) }
        var slug = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "-")
        slug = String(slug.trimmingCharacters(in: CharacterSet(charactersIn: "._-")).prefix(80))
        guard !slug.isEmpty else { return nil }
        let day = dateText(firstDay(clips), fallback: false)
        if day.isEmpty || slug.prefixMatch(of: #/\d{2,4}[-_.]?\d\d[-_.]?\d{2,4}/#) != nil { return slug }
        return "\(day)_\(slug)"
    }

    // MARK: finding clips

    /// All folders under base that match parts, e.g. ["*_CINE", "Clip"].
    func follow(_ base: String, _ parts: ArraySlice<String>) -> [String] {
        guard let first = parts.first else { return [base] }
        return subdirs(base).filter { fnmatch(first.lowercased(), basename($0).lowercased(), 0) == 0 }
            .flatMap { follow($0, parts.dropFirst()) }
    }

    func resolve(_ vol: String, _ pattern: String) -> [String] {
        let parts = pattern.split(separator: "/").map(String.init)
        var found = follow(vol, parts[...])
        if let first = parts.first, fnmatch(first.lowercased(), basename(vol).lowercased(), 0) == 0 {
            found += follow(vol, parts.dropFirst())     // some readers mount a card's own folder as the drive
        }
        return found
    }

    func filesIn(_ folder: String, _ exts: Set<String>, _ depth: Int, top: Bool = true) throws -> [String] {
        let list: [(name: String, path: String, mode: mode_t)]
        do { list = try entries(folder) } catch {
            if top { throw error }                  // an unreadable card must never look like an empty one
            return []
        }
        var out: [String] = []
        for e in list where !e.name.hasPrefix(".") && !skipDirs.contains(e.name.lowercased()) {
            if e.mode == S_IFREG {
                if exts.contains(ext(e.name)) { out.append(e.path) }
            } else if depth > 0 && e.mode == S_IFDIR {
                out += try filesIn(e.path, exts, depth - 1, top: false)
            }
        }
        return out
    }

    func findClips(_ vol: String) throws -> [Clip] {
        var clips: [Clip] = [], seen = Set<String>()
        for r in rules {
            for pattern in r.folders {
                for folder in resolve(vol, pattern) {
                    for p in try filesIn(folder, Set(r.ext), r.depth) where !seen.contains(p) {
                        seen.insert(p)
                        var st = stat()
                        guard stat(p, &st) == 0 else { throw SystemError() }
                        let name = basename(p)
                        let mtime = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
                        let label = !r.label.isEmpty ? r.label : r.to == "photo" ? Presets.photoLabel(ext(name)) : String(ext(name).dropFirst()).uppercased()
                        clips.append(Clip(label: label,
                                          to: r.to, name: name, path: p, size: Int64(st.st_size), mtime: mtime,
                                          proxyFolders: r.proxies))
                    }
                }
            }
        }
        return clips.sorted { ($0.mtime, $0.name) < ($1.mtime, $1.name) }
    }

    /// Every clip already in a destination, wherever it was filed, with where its copies are.
    /// Folders that haven't changed since the last import aren't read again (see ScanIndex).
    func alreadyThere(_ root: String) throws -> [Key: [String]] {
        let file = supportDir.appendingPathComponent("scans")
            .appendingPathComponent(SHA256.hash(data: Data(realPath(root).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() + ".json")
        let wanted = exts.sorted()
        var index = ScanIndex(root: root, exts: wanted, folders: [:])
        var seen: [Key: [String]]
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(ScanIndex.self, from: data),
           saved.root == root, saved.exts == wanted, let s = try? scan(root, saved.folders, into: &index) {
            seen = s
        } else {                                    // no saved scan, or it no longer fits: read everything
            index.folders = [:]
            seen = try scan(root, [:], into: &index)
        }
        try? makeDirs(file.deletingLastPathComponent().path)
        try? JSONEncoder().encode(index).write(to: file, options: .atomic)
        return seen
    }

    private func scan(_ root: String, _ before: [String: ScanIndex.Folder], into index: inout ScanIndex) throws -> [Key: [String]] {
        var seen: [Key: [String]] = [:]
        let settled = Date().timeIntervalSince1970 - 5
        func walk(_ dir: String) throws {
            var st = stat()
            guard stat(dir, &st) == 0 else { throw SystemError() }
            let stamp = [Int64(st.st_ino), Int64(st.st_mtimespec.tv_sec), Int64(st.st_mtimespec.tv_nsec)]
            var folder = ScanIndex.Folder(stamp: stamp, subdirs: [], clips: [:])
            var keep = Double(st.st_mtimespec.tv_sec) < settled     // changed just now: read it again next time
            if let old = before[dir], old.stamp == stamp {
                folder = old
            } else {
                for e in try entries(dir) {         // an unreadable destination must never look like an empty one
                    if e.mode == S_IFDIR {
                        if !e.name.hasPrefix(".") { folder.subdirs.append(e.name) }
                    } else if e.name.hasPrefix(".") {
                        if e.name.hasSuffix(".importing") { unlink(e.path); keep = false }    // our own unfinished copy
                    } else if exts.contains(ext(e.name)), let size = fileSize(e.path) {
                        folder.clips[e.name] = size
                    }
                }
            }
            if keep { index.folders[dir] = folder }
            for (name, size) in folder.clips { for k in keys(name, size) { seen[k, default: []].append(join(dir, name)) } }
            for sub in folder.subdirs { try walk(join(dir, sub)) }
        }
        try walk(root)
        return seen
    }

    /// Where a clip seems to be on a destination already: the scan found it, and it's still there with the same size.
    /// (A saved scan can't see a file changed in place, so each one is looked at again before it's skipped.)
    func copies(_ seen: [Key: [String]], _ key: Key) -> [String] {
        (seen[key] ?? []).filter { fileSize($0) == key.size }
    }

    /// Whether a file named like `other` belongs to the clip named like `clip` (names without extensions):
    /// the same name (DJI_0001.SRT), the name plus a code (Sony C0001M01.XML, proxy C0001S03.MP4),
    /// or GoPro's own naming (GX010001.MP4, its proxy GL010001.LRV).
    func belongs(_ other: String, to clip: String) -> Bool {
        let o = other.lowercased(), c = clip.lowercased()
        if o == c { return true }
        if o.hasPrefix(c), let next = o.dropFirst(c.count).first, next.isLetter { return true }
        return o.count == c.count && o.first == "g" && c.first == "g" && o.dropFirst(2) == c.dropFirst(2)
    }

    /// The clip's metadata files next to it, and its proxies (next to it, or in the camera's proxy folder).
    func extras(for c: Clip, on vol: String) -> [Extra] {
        let clipStem = stem(c.name)
        var out: [Extra] = []
        for e in (try? entries(dirname(c.path))) ?? [] where e.mode == S_IFREG && !e.name.hasPrefix(".") {
            let x = ext(e.name)
            guard Presets.metadata.contains(x) || Presets.proxies.contains(x), belongs(stem(e.name), to: clipStem),
                  let size = fileSize(e.path) else { continue }
            out.append(Extra(path: e.path, name: e.name, size: size, proxy: Presets.proxies.contains(x)))
        }
        for pattern in c.proxyFolders {
            for folder in resolve(vol, pattern) {
                for e in (try? entries(folder)) ?? [] where e.mode == S_IFREG && !e.name.hasPrefix(".")
                    && belongs(stem(e.name), to: clipStem) && !Presets.metadata.contains(ext(e.name)) {
                    if let size = fileSize(e.path) { out.append(Extra(path: e.path, name: e.name, size: size, proxy: true)) }
                }
            }
        }
        return out
    }

    /// Where an extra goes, next to its clip saved at clipPath. Proxies go in a Proxy folder with the clip's
    /// name, where DaVinci Resolve and Premiere can find them.
    func target(of x: Extra, nextTo clipPath: String) -> String {
        let folder = dirname(clipPath)
        guard x.proxy else { return join(folder, x.name) }
        var e = (x.name as NSString).pathExtension
        if ["lrf", "lrv"].contains(e.lowercased()) { e = "mp4" }        // DJI and GoPro proxies are MP4 files
        return join(folder, "Proxy/" + stem(basename(clipPath)) + (e.isEmpty ? "" : "." + e))
    }

    func recentProjects() -> [(name: String, when: Date)] {
        let dirs = ((try? entries(dest)) ?? []).filter { !$0.name.hasPrefix(".") && isDir($0.path) }
        let dated = dirs.map { d -> (name: String, when: Date) in
            let m = (try? FileManager.default.attributesOfItem(atPath: d.path)[.modificationDate]) as? Date
            return (d.name, m ?? .distantPast)
        }
        return Array(dated.sorted { $0.when > $1.when }.prefix(100))
    }

    /// A few clips spread across the card, for the pop-up's thumbnails.
    func thumbnails(_ clips: [Clip]) -> [[String: String]] {
        func spread(_ list: [Clip], _ n: Int) -> [Clip] {
            list.count <= n ? list : (0..<n).map { list[$0 * (list.count - 1) / max(n - 1, 1)] }
        }
        let videos = spread(clips.filter { $0.to == "video" }, 6)
        // fill up with photos, the JPEG of a RAW+JPEG pair rather than both
        var seen = Set<String>()
        let photos = clips.filter { $0.to == "photo" }.sorted { $0.label == "JPEG" && $1.label != "JPEG" }
            .filter { seen.insert(stem($0.name).lowercased()).inserted }.sorted { $0.mtime < $1.mtime }
        return (videos + spread(photos, 6 - videos.count)).map { ["path": $0.path, "name": $0.name] }
    }

    // MARK: the current shoot

    /// The last import, so the next card of the same shoot can go to the same project with one key.
    struct Shoot: Codable { var project: String, time: Date, cards: Int }
    var shootFile: URL { supportDir.appendingPathComponent("last_import.json") }

    func currentShoot() -> Shoot? {
        guard config.shootHours > 0, let data = try? Data(contentsOf: shootFile),
              let s = try? JSONDecoder().decode(Shoot.self, from: data),
              Date().timeIntervalSince(s.time) < Double(config.shootHours) * 3600 else { return nil }
        return s
    }

    func remember(_ project: String) {
        var s = currentShoot().flatMap { $0.project == project ? $0 : nil } ?? Shoot(project: project, time: Date(), cards: 0)
        s.cards += 1
        s.time = Date()
        try? JSONEncoder().encode(s).write(to: shootFile, options: .atomic)
    }

    // MARK: asking

    /// Returns a project folder name, or nil to skip this card.
    func askProject(_ window: Window, _ card: String, _ clips: [Clip], _ fallback: String) -> String? {
        if let answer = testAnswer {        // tests: SKIP, CURRENT (the current shoot, like pressing Return), or a name
            if answer == "SKIP" { return nil }
            if answer == "CURRENT" {
                let shoot = currentShoot()?.project
                logLine("current shoot:", shoot ?? "none")
                return shoot.flatMap { s in recentProjects().contains { $0.name == s } ? s : nil } ?? fallback
            }
            return folderName(answer, clips) ?? fallback
        }
        var order: [String] = [], counts: [String: Int] = [:]
        for c in clips {
            if counts[c.label] == nil { order.append(c.label) }
            counts[c.label, default: 0] += 1
        }
        let kinds = order.enumerated().sorted { (counts[$0.1]!, -$0.0) > (counts[$1.1]!, -$1.0) }
            .map { "\(counts[$0.1]!) \($0.1)" }.joined(separator: ", ")
        let recent = recentProjects()
        let names = recent.map(\.name)
        let day = dateText(firstDay(clips), fallback: false)
        let shot = DateFormatter.localizedString(from: firstDay(clips), dateStyle: .medium, timeStyle: .none)
        var message: [String: Any] = [
            "type": "ask", "card": card, "summary": "\(things(clips)) · \(gb(total(clips)))", "about": "\(kinds) · shot \(shot)",
            "seconds": config.autoImportSeconds, "projects": names, "untitled": fallback, "prefix": day.isEmpty ? "" : day + "_",
            "recent": recent.map { ["name": $0.name, "when": $0.when.timeIntervalSince1970] },
            "thumbs": thumbnails(clips)]
        if let shoot = currentShoot(), names.contains(shoot.project) {
            message["current"] = ["name": shoot.project, "cards": shoot.cards, "when": shoot.time.timeIntervalSince1970]
        }
        let sent = window.send(message)
        guard sent else { return fallback }
        let reply = window.reply()
        let action = reply["action"] as? String ?? "", value = reply["value"] as? String ?? ""
        logLine("answer:", action, value)
        switch action {
        case "skip": return nil
        case "existing" where names.contains(value): return value
        case "new": return folderName(value, clips) ?? fallback
        default: return fallback               // no answer, or no window: never lose the import
        }
    }

    // MARK: importing

    /// A clip to copy, and the drives it still has to go to.
    struct Work {
        let clip: Clip; var roots: [String]; let extras: [Extra]
        var bytes: Int64 { clip.size + extras.reduce(0) { $0 + $1.size } }
    }
    /// Files up to this size are copied a few at a time: with small ones, most of the time goes on waiting for the drive.
    static let small: Int64 = 100 << 20
    /// The project each connected card went to, for Try Again.
    var projects: [String: String] = [:]

    /// Counts bytes copied and bytes checked, and keeps the window up to date. Several copies may report to it at once.
    final class Progress {
        let window: Window, title: String, detail: String
        private let lock = NSLock()
        private var n: Int, clip = 1, comparing = false        // comparing: with clips that were there already
        private var toCopy: Int64, toCheck: Int64, copied: Int64 = 0, checked: Int64 = 0
        private var copyTime = 0.0, checkTime = 0.0, copyBytes = 0.0, checkBytes = 0.0      // for the average speeds
        private var overlapped = false
        private var lastStep = Date(), last = Date.distantPast, lastCopy = Date.distantPast
        /// The last few seconds of one kind of step, for the speed right now.
        private var recent: [(at: Date, bytes: Int)] = [], recentIsCopy = true
        /// How long each drive took to write lately, by drive.
        private var writes: [String: [(bytes: Int, seconds: Double)]] = [:]
        private(set) var slow: [String: Double] = [:]           // drives that write slowly, and their speed in MB/s
        let start = Date()

        init(_ window: Window, _ card: String, clips: [Clip], copy: Int64, check: Int64, _ project: String) {
            self.window = window; n = clips.count; detail = "\(card) to \(spoken(project).title)"
            title = "Importing " + things(clips).replacingOccurrences(of: "clip", with: "Clip").replacingOccurrences(of: "photo", with: "Photo")
            toCopy = copy; toCheck = check
        }
        /// The next part of the import: n files, copying them or comparing them with the card.
        func begin(_ n: Int, comparing: Bool = false, copy: Int64 = 0, check: Int64 = 0) {
            lock.lock(); defer { lock.unlock() }
            self.n = n; clip = 1; self.comparing = comparing; toCopy += copy; toCheck += check
        }

        /// One file's share of the work. Finishing it counts all of it, even if some was skipped or failed.
        final class Share {
            private let p: Progress, copy: Int64, check: Int64
            private var copied: Int64 = 0, checked: Int64 = 0
            init(_ p: Progress, copy: Int64, check: Int64) { self.p = p; self.copy = copy; self.check = check }
            func add(_ s: Step) throws {
                if p.window.stop { throw Stopped() }
                p.lock.lock(); defer { p.lock.unlock() }
                switch s {
                case .copied(let b): copied += Int64(b); p.copied += Int64(b); p.stepped(b, copy: true)
                case .checked(let b): checked += Int64(b); p.checked += Int64(b); p.stepped(b, copy: false)
                case .wrote: break
                }
            }
            func finish() {
                p.lock.lock(); defer { p.lock.unlock() }
                p.copied += copy - copied; p.checked += check - checked
                p.clip += 1
            }
        }

        /// A drive took this long to write something. Only for big files copied one at a time, or drives look slower than they are.
        func wrote(_ drive: String, _ bytes: Int, _ seconds: Double) {
            lock.lock(); defer { lock.unlock() }
            var list = writes[drive, default: []]
            list.append((bytes, seconds))
            var busy = list.reduce(0) { $0 + $1.seconds }
            while let first = list.first, busy - first.seconds >= 8 { busy -= first.seconds; list.removeFirst() }
            writes[drive] = list
            guard busy >= 8 else { return }
            let speed = Double(list.reduce(0) { $0 + $1.bytes }) / busy / 1e6
            if speed < 80 {
                if slow[drive] == nil { logLine("\(drive) is writing slowly: \(Int(speed)) MB/s") }
                slow[drive] = speed
            } else if speed > 100 { slow[drive] = nil }
        }

        /// For the log: how long it took, and how fast each part was when they took turns (small files overlap).
        var speeds: String {
            lock.lock(); defer { lock.unlock() }
            func rate(_ bytes: Double, _ time: Double) -> String { String(format: "%.0f MB/s", bytes / max(time, 0.001) / 1e6) }
            return "took \(Int(Date().timeIntervalSince(start).rounded())) s"
                + (overlapped ? "" : ": copied at \(rate(copyBytes, copyTime)), checked at \(rate(checkBytes, checkTime))")
        }
        func overlap() { lock.lock(); overlapped = true; lock.unlock() }

        private func stepped(_ bytes: Int, copy: Bool) {
            let now = Date()
            let took = now.timeIntervalSince(lastStep)
            lastStep = now
            if copy { copyTime += took; copyBytes += Double(bytes); lastCopy = now } else { checkTime += took; checkBytes += Double(bytes) }
            // while small files are copied and checked side by side, copying is what's shown
            let showCopy = copy || now.timeIntervalSince(lastCopy) < 1
            if showCopy != recentIsCopy { recent = []; recentIsCopy = showCopy }
            if copy == showCopy { recent.append((now, bytes)) }
            while recent.count > 2 && now.timeIntervalSince(recent[0].at) > 4 { recent.removeFirst() }

            guard now.timeIntervalSince(last) >= 0.25 else { return }
            last = now
            var status = comparing ? "Comparing \(clip) of \(count(n, "file")) already there"
                                   : "\(showCopy ? "Copying" : "Checking") \(min(clip, n)) of \(count(n, "file"))"
            var speed = 0.0
            if let first = recent.first, now.timeIntervalSince(first.at) >= 1 {
                speed = Double(recent.dropFirst().reduce(0) { $0 + $1.bytes }) / now.timeIntervalSince(first.at)
                status += String(format: " · %.0f MB/s", speed / 1e6)
            }
            var title = title
            if now.timeIntervalSince(start) > 5 {
                // a drive that has slowed down is likely to stay slow, so go by its speed now
                let copying = !slow.isEmpty && showCopy && speed > 0 ? speed : copyBytes / max(copyTime, 0.001)
                let checking = checkBytes / max(checkTime, 0.001)
                let known = max(copying, checking, 1)
                let left = Double(max(toCopy - copied, 0)) / (copying > 0 ? copying : known) + Double(max(toCheck - checked, 0)) / (checking > 0 ? checking : known)
                title = (left > 5400 ? String(format: "About %.1f hours", left / 3600) :
                                  left >= 90 ? "About \(count(Int((left / 60).rounded()), "minute"))" :
                                  left > 45 ? "About a minute" : "Less than a minute") + " left"
            }
            var message: [String: Any] = ["type": "progress", "title": title, "detail": detail, "status": status,
                                          "fraction": min(Double(copied + checked) / Double(max(toCopy + toCheck, 1)), 1)]
            if showCopy, let s = slow.min(by: { $0.value < $1.value }) {
                message["note"] = "\(s.key) is writing slowly, about \(Int(s.value.rounded())) MB/s. Every file is still checked; it just takes longer."
            }
            window.send(message)
        }
    }

    func csvCell(_ value: Any) -> String {
        var text = "\(value)"
        if let c = text.first, "=+-@\t\r".contains(c) { text = "'" + text }      // never a formula in Excel or Numbers
        if text.contains(where: { ",\"\r\n".contains($0) }) { text = "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return text
    }

    func saveLog(_ project: String, _ folderPath: String, _ rows: [[Any]]) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        let stamp = f.string(from: Date())
        var folder = expand(config.logFolder), name = "\(stamp)_\(project).csv"
        if config.logFolder.isEmpty || volumeOf(folder).map({ !isMount($0) }) == true {
            folder = folderPath; name = "Import Log \(stamp).csv"
        }
        let lines = ([["clip", "bytes", "saved as", "sha256 or status"]] + rows).map { $0.map(csvCell).joined(separator: ",") }
        do {
            try makeDirs(folder)
            try Data((lines.joined(separator: "\r\n") + "\r\n").utf8).write(to: URL(fileURLWithPath: join(folder, name)))
        } catch {
            logLine("could not save import log", plain(error))
        }
    }

    /// Returns true when finished with this card, false to try again later (destination missing).
    /// again: the project of this card's last try, when Try Again was pressed. It isn't asked for again, and the card
    /// is checked even when there's nothing left to copy.
    func importCard(_ vol: String, retrying: Bool = false, again: String? = nil) throws -> Bool {
        let card = basename(vol)
        let clips = try findClips(vol)
        if clips.isEmpty {
            if retrying { showResult(false, "No Clips Found", "Unload couldn’t find any clips on “\(card)” this time.", card: vol) }
            return true
        }
        if dest.isEmpty {
            showResult(false, "Choose Where Clips Go", "Open Unload and choose a destination folder, then connect “\(card)” again.")
            return true
        }
        guard try ready(dest) else { return false }
        let backupHere = try !backup.isEmpty && ready(backup)

        // which drives each clip still has to go to
        let seen = try alreadyThere(dest)
        let seenBackup = backupHere ? try alreadyThere(backup) : [:]
        var plan: [Work] = [], there: [(clip: Clip, root: String, copies: [String])] = []
        for c in clips {
            let key = Key(name: c.name.lowercased(), size: c.size)
            var roots: [String] = []
            for (root, seen) in [(dest, seen)] + (backupHere ? [(backup, seenBackup)] : []) {
                let found = copies(seen, key)
                if found.isEmpty { roots.append(root) } else { there.append((c, root, found)) }
            }
            if !roots.isEmpty { plan.append(Work(clip: c, roots: roots, extras: config.copyExtras ? extras(for: c, on: vol) : [])) }
        }
        let new = plan.map(\.clip)
        let old = clips.count - new.count
        logLine("\(card): \(clips.count) clips, \(old) already copied, \(new.count) new" + (backupHere ? " (with backup)" : ""))
        if new.isEmpty && again == nil {
            let all = "Everything on “\(card)” is already in \(destName)" + (backupHere ? " and \(backupName)" : "") + ", going by name and size."
            if retrying { showResult(false, "No New Clips", all, card: vol) } else { notify("No New Clips", all) }
            return true
        }
        for root in [dest] + (backupHere ? [backup] : []) {
            let needed = plan.filter { $0.roots.contains(root) }.reduce(Int64(0)) { $0 + $1.clip.size + $1.extras.reduce(0) { $0 + $1.size } }
            var fs = statfs()
            guard statfs(root, &fs) == 0 else { throw SystemError() }
            let free = Double(fs.f_bavail) * Double(fs.f_bsize) - config.spareGB * 1e9
            let name = root == dest ? destName : backupName
            if Double(needed) > free {
                showResult(false, "Not Enough Space", "Nothing was copied from “\(card)”. The new clips need \(gb(needed)), "
                           + "and \(name) has \(gb(Int64(max(free, 0)))) to spare.", card: vol)
                return true
            }
        }

        let lower = card.lowercased()
        let tag = lower.hasPrefix("untitled") || lower.hasPrefix("no name") ? "Import" : card.replacing(#/[^\w-]+/#, with: "-")
        let day = dateText(firstDay(new.isEmpty ? clips : new), fallback: false)
        let fallback = day.isEmpty ? "Untitled-\(tag)" : "\(day)_Untitled-\(tag)"
        let window = sessionWindow()
        window.clearStop()
        guard let project = again ?? askProject(window, card, new, fallback) else {
            logLine(card, "skipped by user")
            return true
        }
        projects[vol] = project

        let projectPath = join(dest, project)
        for root in [dest] + (backupHere ? [backup] : []) where !exists(join(root, project)) {
            for s in config.subfolders { try makeDirs(join(join(root, project), s)) }
        }
        logLine("copying \(things(new)), \(gb(total(new))), to \(project)" + (backupHere ? " and its backup" : ""))
        let progress = Progress(window, card, clips: new, copy: plan.reduce(0) { $0 + $1.bytes },
                                check: plan.reduce(0) { $0 + $1.bytes * Int64($1.roots.count) } + there.reduce(0) { $0 + $1.clip.size }, project)
        let awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Importing clips")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        var copied: [Clip] = [], failed: [(String, String)] = [], rows: [[Any]] = [], forResolve: [Resolve.Item] = []
        var photos: [String] = []           // new photos on the main drive, for Lightroom
        var sums: [String: String] = [:]    // checksums of the card's files, by path
        /// What came of one clip: put together in the card's order, whichever finished first.
        struct Outcome { var rows: [[Any]] = [], sum: String?, photo: String?, resolve: Resolve.Item?, problem: String? }
        func copyOne(_ p: Work, alone: Bool, finished: () -> Int, of total: Int) -> Outcome {
            let c = p.clip
            var out = Outcome()
            let share = Progress.Share(progress, copy: p.bytes, check: p.bytes * Int64(p.roots.count))
            defer { share.finish() }
            let main = dest + "/", mainName = destTitle, backupTitle = "The backup drive \(backupName)"
            let tick: (Step) throws -> Void = { step in
                if alone, case .wrote(let path, let bytes, let seconds) = step {
                    progress.wrote(path.hasPrefix(main) ? mainName : backupTitle, bytes, seconds)
                }
                try share.add(step)
            }
            var folder = c.to == "audio" ? config.audioFolder : c.to == "photo" ? config.photoFolder : config.videoFolder
            if config.dayFolders { folder = join(folder, dateText(c.mtime)) }
            do {
                let results = try copyVerified(c.path, to: p.roots.map { join(join(join($0, project), folder), c.name) }, tick: tick)
                let saved = results[0].1
                out.sum = results.map(\.0).first { $0 != "already there" }
                out.rows.append([c.name, c.size, String(saved.dropFirst(join(p.roots[0], project).count + 1)), results[0].0])
                // the clip's metadata and proxies go next to it, wherever it was saved
                var proxy: String?
                for x in p.extras {
                    let xr = try copyVerified(x.path, to: results.map { target(of: x, nextTo: $0.1) }, tick: tick)
                    out.rows.append([x.name, x.size, String(xr[0].1.dropFirst(join(p.roots[0], project).count + 1)), xr[0].0])
                    if x.proxy && p.roots[0] == dest { proxy = xr[0].1 }
                }
                if p.roots[0] == dest && c.to == "photo" { out.photo = saved }
                if p.roots[0] == dest && c.to != "photo" {
                    out.resolve = Resolve.Item(bins: folder.split(separator: "/").map(String.init), path: saved, proxy: proxy)
                }
                logLine("\(finished())/\(total) verified \(c.name)" + (basename(saved) == c.name ? "" : " as \(basename(saved))")
                        + (p.extras.isEmpty ? "" : " with \(p.extras.count) extra files"))
            } catch {
                logLine("FAILED", c.name, plain(error))
                out.problem = interrupted(error) ?? plain(error)
                out.rows.append([c.name, c.size, "", "FAILED: \(plain(error))"])
            }
            return out
        }
        func copyAll(_ plan: [Work]) {
            let outcomes = Locked([Outcome?](repeating: nil, count: plan.count)), verified = Locked(0)
            let ended = Locked<String?>(nil)            // why the rest can't be copied
            func run(_ i: Int, alone: Bool) {
                let o = copyOne(plan[i], alone: alone, finished: { verified.update { $0 += 1; return $0 } }, of: plan.count)
                if o.problem != nil, let why = interrupted(nil) { ended.set(why) }
                outcomes.update { $0[i] = o }
            }
            var i = 0
            while i < plan.count && ended.get() == nil {
                // big files one at a time, and small ones that follow each other four at a time
                let group = i..<(plan[i...].firstIndex { $0.bytes > Importer.small } ?? plan.count)
                if group.count < 2 { run(i, alone: true); i += 1; continue }
                let next = Locked(group.lowerBound)
                progress.overlap()
                DispatchQueue.concurrentPerform(iterations: min(4, group.count)) { _ in
                    while ended.get() == nil {
                        let k = next.update { n in defer { n += 1 }; return n }
                        if k >= group.upperBound { return }
                        run(k, alone: false)
                    }
                }
                i = group.upperBound
            }
            for (p, o) in zip(plan, outcomes.get()) {
                guard let o else { failed.append((p.clip.name, ended.get() ?? "It wasn’t copied.")); continue }    // never got to it
                rows += o.rows
                if let why = o.problem { failed.append((p.clip.name, why)); continue }
                copied.append(p.clip)
                if let s = o.sum { sums[p.clip.path] = s }
                if let photo = o.photo { photos.append(photo) }
                if let item = o.resolve { forResolve.append(item) }
            }
        }
        /// Why nothing more can be copied or checked, or nil when only this file is the problem.
        func interrupted(_ error: Error?) -> String? {
            !exists(vol) ? "The card was disconnected." :
            !isDir(dest) ? "\(destTitle) was disconnected." :
            backupHere && !isDir(backup) ? "The backup drive \(backupName) was disconnected." :
            error is Stopped || window.stop ? "The import was stopped." : nil
        }
        copyAll(plan)

        // Clips that were there already went by name and size. Compare them with the card too, before calling it safe
        // to format: one that turns out to be different is copied after all.
        var unchecked: [(String, String)] = [], different: [Work] = [], matched = Set<String>()
        progress.begin(there.count, comparing: true)
        for t in there {
            let c = t.clip
            let share = Progress.Share(progress, copy: 0, check: c.size)
            defer { share.finish() }
            do {
                if let why = interrupted(nil) { throw ImportProblem(message: why) }
                let stopped: (Int) throws -> Void = { _ in if window.stop { throw Stopped() } }
                func hash(_ copy: String, tick: (Int) throws -> Void) throws -> String? {
                    do { return try readHash(copy, tick: tick) }
                    catch let e as Stopped { throw e }
                    catch { logLine("could not read", copy, plain(error)); return nil }       // no good as a copy
                }
                // the card and the copy are on different drives, so they're read at the same time
                var known = sums[c.path], first: String?
                try together([{ if known == nil { known = try readHash(c.path, tick: stopped) } },
                              { first = try hash(t.copies[0]) { try share.add(.checked($0)) } }])
                guard let sum = known else { throw ImportProblem(message: "It couldn’t be read.") }
                sums[c.path] = sum
                let same = try first == sum ? t.copies[0] : t.copies.dropFirst().first { try hash($0, tick: stopped) == sum }
                if let same {
                    matched.insert(c.path)
                    rows.append([c.name, c.size, String(same.dropFirst(t.root.count + 1)), sum])
                } else if let why = interrupted(nil) {
                    throw ImportProblem(message: why)
                } else {
                    logLine("\(c.name) is different from the copy that was there: copying it")
                    if let i = different.firstIndex(where: { $0.clip.path == c.path }) { different[i].roots.append(t.root) }
                    else { different.append(Work(clip: c, roots: [t.root], extras: config.copyExtras ? extras(for: c, on: vol) : [])) }
                }
            } catch {
                logLine("NOT CHECKED", c.name, plain(error))
                if !unchecked.contains(where: { $0.0 == c.name }) && !failed.contains(where: { $0.0 == c.name }) {
                    unchecked.append((c.name, interrupted(error) ?? plain(error)))
                }
            }
        }
        different.forEach { matched.remove($0.clip.path) }
        if !different.isEmpty {
            progress.begin(different.count, copy: different.reduce(0) { $0 + $1.bytes },
                           check: different.reduce(0) { $0 + $1.bytes * Int64($1.roots.count) })
            copyAll(different)
        }
        let newly = Set(copied.map(\.path)), bad = Set((failed + unchecked).map(\.0))
        let checked = clips.filter { matched.contains($0.path) && !newly.contains($0.path) && !bad.contains($0.name) }
        logLine("\(matched.count) already there and the same as the card, \(different.count) different, \(unchecked.count) not checked")
        logLine(progress.speeds)
        saveLog(project, projectPath, rows)
        if !copied.isEmpty && project != fallback && again == nil { remember(project) }     // an unanswered "Untitled" import isn't a shoot

        var afterNote = ""
        if config.resolveProject && !forResolve.isEmpty && !window.stop {
            window.send(["type": "progress", "title": "Adding to DaVinci Resolve", "detail": spoken(project).title, "fraction": 1.0,
                         "status": "Adding \(count(forResolve.count)) to the project…"])
            afterNote = addToResolve(project, forResolve)
        }
        if config.lightroom && !photos.isEmpty && !window.stop { afterNote += openInLightroom(photos) }

        let folder = isDir(projectPath) ? projectPath : nil
        let stillThere = exists(vol) ? vol : nil
        let were = { (n: Int) in n == 1 ? "was" : "were" }
        let done = copied.count
        let places = backupHere ? "\(destName) and \(backupName)" : destName
        // what went well, in a sentence or two
        var good = done > 0 ? ["\(things(copied)) \(were(done)) copied to \(places) and checked."] : []
        if !checked.isEmpty {
            let one = checked.count == 1
            good.append(done > 0 ? "\(things(checked)) already there \(one ? "matches" : "match") the card too."
                                 : "\(things(checked)) already on \(places) \(one ? "matches" : "match") the card.")
        }
        if !failed.isEmpty || !unchecked.isEmpty {
            var bad: [String] = []
            if !failed.isEmpty { bad.append("\(count(failed.count, "file")) \(were(failed.count))n’t copied.") }
            if !unchecked.isEmpty { bad.append("\(count(unchecked.count, "file")) already there \(were(unchecked.count))n’t compared with the card.") }
            if done > 0 { bad.append("\(things(copied)) \(were(done)) copied and checked.") }
            showResult(false, "Don’t format \(card) yet", bad.joined(separator: " "),
                       failed: failed + unchecked,
                       next: stillThere == nil ? "Connect the card again and Unload copies just what’s missing."
                                               : "Click Try Again to pick up where it left off.",
                       folder: folder, window: window, card: stillThere,
                       short: window.stop ? "Stopped, \(things(copied)) copied"
                            : failed.isEmpty ? "\(count(unchecked.count, "file")) not checked" : "\(count(failed.count, "file")) not copied")
        } else if !backup.isEmpty && !backupHere {
            showResult(false, "Don’t format \(card) yet",
                       (good + ["The backup drive \(backupName) isn’t connected."]).joined(separator: " ") + afterNote,
                       next: stillThere == nil ? "Connect the backup drive and the card again to back them up."
                                               : "Connect the backup drive, then click Try Again.",
                       folder: folder, window: window, card: stillThere, short: "Copied, not backed up yet")
        } else {
            showResult(true, "\(card) is safe to format", good.joined(separator: " ") + afterNote, folder: folder, window: window, card: stillThere,
                       short: done > 0 ? "\(things(copied)) copied and checked" : "\(things(checked)) checked")
        }
        return true
    }

    /// Opens the new photos in Lightroom, ready to add. Returns a sentence for the result.
    func openInLightroom(_ photos: [String]) -> String {
        if testAnswer != nil {
            logLine("LIGHTROOM:", photos.count, "photos")
            return " The photos are open in Lightroom."
        }
        do {
            try Lightroom.open(photos)
            logLine("opened \(photos.count) photos in", Lightroom.name)
            return " The photos are open in \(Lightroom.name), ready to add."
        } catch {
            logLine("Lightroom:", plain(error))
            return " They couldn’t be opened in Lightroom: \(plain(error))"
        }
    }

    /// Adds the clips to the DaVinci Resolve project named after the project folder. Returns a sentence for the result.
    func addToResolve(_ project: String, _ items: [Resolve.Item]) -> String {
        if testAnswer != nil {          // tests: show what would be added
            logLine("RESOLVE:", project, items.map { ($0.bins + [basename($0.path)]).joined(separator: "/") + ($0.proxy == nil ? "" : " +proxy") })
            return " They’re in the DaVinci Resolve project “\(project)”."
        }
        do {
            let n = try Resolve.add(project: project, items: items) { logLine($0) }
            logLine("added \(n) clips to DaVinci Resolve project", project)
            return " They’re in the DaVinci Resolve project “\(project)”."
        } catch {
            logLine("DaVinci Resolve:", plain(error))
            return " They couldn’t be added to DaVinci Resolve: \(plain(error))"
        }
    }

    // MARK: watching

    /// Connected drives that hold clips: path -> identity.
    func cards() -> [String: Key] {
        var out: [String: Key] = [:], alive = Set<Key>()
        for v in subdirs(volumesDir) {
            if realPath(v) == "/" || isDestinationDrive(v) || config.ignoreDrives.contains(basename(v)) { continue }
            do {
                var st = stat()
                guard stat(v, &st) == 0 else { throw SystemError() }
                let ident = Key(name: "\(st.st_dev)", size: Int64(st.st_ino))
                alive.insert(ident)
                if known[ident] == nil {
                    _ = try entries(v)              // throws if macOS is blocking access
                    known[ident] = !(try findClips(v)).isEmpty
                }
                if known[ident] == true { out[v] = ident }
            } catch {
                if !blocked.contains(v) {
                    blocked.insert(v)
                    logLine("could not read", v, plain(error))
                    if let e = error as? SystemError, e.blocked {
                        showResult(false, "Can’t Read “\(basename(v))”", plain(e) + " Then connect the card again.")
                    }
                }
            }
        }
        known = known.filter { alive.contains($0.key) }     // ejected drives are searched again if they come back
        return out
    }

    func run() {
        try? makeDirs(supportDir.path)
        let lock = open(supportDir.appendingPathComponent(".lock").path, O_WRONLY | O_CREAT, 0o644)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { return }   // already running; that copy will notice the new card
        if testAnswer == nil { Thread.sleep(forTimeInterval: 2) }
        var handled: [String: Key] = [:], waiting = Set<String>()
        while true {
            let present = cards()
            handled = handled.filter { present[$0.key] == $0.value }
            waiting.formIntersection(present.keys)
            projects = projects.filter { present[$0.key] != nil }
            var again: [String: String] = [:], retrying = Set<String>()
            for vol in Window.takeRetries() {
                if present[vol] == nil {
                    showResult(false, "Don’t format \(basename(vol)) yet", "The card isn’t connected.",
                               next: "Connect the card again and Unload copies just what’s missing.")
                    continue
                }
                logLine("trying again:", basename(vol))
                handled[vol] = nil
                waiting.remove(vol)
                retrying.insert(vol)
                again[vol] = projects[vol]
            }
            for (vol, ident) in present.sorted(by: { $0.key < $1.key }) where handled[vol] == nil {
                do {
                    if try importCard(vol, retrying: retrying.contains(vol), again: again[vol]) {
                        handled[vol] = ident
                    } else if !waiting.contains(vol) {
                        waiting.insert(vol)
                        showResult(false, "\(destTitle) Isn’t Connected",
                                   "There are clips on “\(basename(vol))”. Connect \(destName) to start the import.")
                    }
                } catch {
                    handled[vol] = ident
                    logLine("ERROR", plain(error))
                    showResult(false, "Don’t format \(basename(vol)) yet", "The import couldn’t finish. \(plain(error))", card: exists(vol) ? vol : nil)
                }
            }
            if testAnswer != nil || (present.isEmpty && !Window.anyOpen) { return }
            for _ in 0..<20 where !Window.retryWaiting { Thread.sleep(forTimeInterval: 0.25) }     // stay until every card is ejected, watching for more
        }
    }
}

/// --watch
func runImporter() -> Never {
    setvbuf(stdout, nil, _IOLBF, 0)
    signal(SIGTERM, SIG_IGN)
    let off = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    off.setEventHandler {
        logLine("switched off")
        Window.closeAll()
        unfinished.get().forEach { unlink($0) }             // never leave a half-copied file behind
        exit(0)
    }
    off.resume()
    let config = Config.load(supportDir.appendingPathComponent("config.json")) { logLine($0) }
    let env = ProcessInfo.processInfo.environment
    let update = env["UNLOAD_SUPPORT"] != nil ? nil : Updates.checkInBackground { v in
        logLine("Unload \(v) is available")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Bundle.main.executablePath!)
        p.arguments = ["--notify", "Unload \(v) Is Available", "Open Unload to download the new version."]
        try? p.run(); p.waitUntilExit()
    }
    Importer(config: config).run()
    _ = update?.wait(timeout: .now() + 10)
    exit(0)
}
