import CryptoKit
import Foundation

// Copying a clip safely: SHA-256 while copying, a full flush to the drive, a read-back check from disk,
// and only then the real name. Nothing on the card is ever written to.
//
// To be quick, whatever can happen at the same time does: while one piece is being written (to both drives)
// and added to the checksum, the next is read from the card. The steps themselves always run in that order.

/// An error from the operating system, kept with its number so it can be explained in plain words.
struct SystemError: Error {
    let code: Int32
    init(_ code: Int32 = errno) { self.code = code }
    var blocked: Bool { code == EACCES || code == EPERM }
    var text: String { String(cString: strerror(code)) }
}

/// A problem Unload found itself, in words for the user.
struct ImportProblem: Error { let message: String }

/// The user pressed Stop.
struct Stopped: Error {}

func plain(_ e: Error) -> String {
    switch e {
    case let e as SystemError where e.blocked:
        return "macOS blocked access. Allow Removable Volumes for Unload in System Settings > Privacy & Security > Files & Folders."
    case let e as SystemError: return e.text + "."
    case let e as ImportProblem: return e.message
    case is Stopped: return "The import was stopped."
    default: return e.localizedDescription
    }
}

let chunk = 8 << 20

/// The copies being written right now, so they can be removed if Unload is switched off mid-copy.
let unfinished = Locked<[String]>([])

final class Locked<T>: @unchecked Sendable {
    private var value: T
    private let lock = NSLock()
    init(_ value: T) { self.value = value }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ new: T) { lock.lock(); value = new; lock.unlock() }
    @discardableResult func update<R>(_ change: (inout T) -> R) -> R { lock.lock(); defer { lock.unlock() }; return change(&value) }
}

/// Runs the jobs at the same time and waits for all of them, then throws the first error, if any.
func together(_ jobs: [() throws -> Void]) throws {
    let failure = Locked<Error?>(nil)
    DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
        do { try jobs[i]() } catch { failure.update { $0 = $0 ?? error } }
    }
    if let e = failure.get() { throw e }
}

/// What a copy has just done, for the progress shown.
enum Step {
    case copied(Int)                                    // bytes, read from the card and written to every drive
    case checked(Int)                                   // bytes, read back
    case wrote(to: String, bytes: Int, seconds: Double) // how long one drive took
}

/// Names being saved right now. Several small files are copied at once, and two can want the same name (or share an
/// XMP file): the second waits, then sees the first one's copy like it would any other.
private enum Claims {
    static let changed = NSCondition()
    static var taken = Set<String>()
    /// NAME_2 counts as NAME, since that's what a second NAME would be saved as.
    static func key(_ path: String) -> String {
        let ns = path.precomposedStringWithCanonicalMapping.lowercased() as NSString
        var root = ns.deletingPathExtension
        while let m = root.firstMatch(of: #/_([2-9]|[1-9][0-9])$/#) { root.removeSubrange(m.range) }
        return root + "." + ns.pathExtension
    }
    static func take(_ keys: Set<String>) {
        changed.lock(); defer { changed.unlock() }
        while !taken.isDisjoint(with: keys) { changed.wait() }      // all or none, so two copies can't wait for each other
        taken.formUnion(keys)
    }
    static func release(_ keys: Set<String>) {
        changed.lock(); taken.subtract(keys); changed.broadcast(); changed.unlock()
    }
}

func fileSize(_ path: String) -> Int64? {
    var st = stat()
    return stat(path, &st) == 0 ? Int64(st.st_size) : nil
}

/// mkdir -p, with errors that plain() can explain.
func makeDirs(_ path: String) throws {
    do { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
    catch {
        let posix = (error as NSError).underlyingErrors.first as NSError?
        throw posix?.domain == NSPOSIXErrorDomain ? SystemError(Int32(posix!.code)) : error
    }
}

private func openFile(_ path: String, _ flags: Int32, _ mode: mode_t = 0) throws -> Int32 {
    while true {
        let fd = open(path, flags, mode)
        if fd >= 0 {
            _ = fcntl(fd, F_NOCACHE, 1)          // bypass the memory cache, so checks read the real disk
            return fd
        }
        if errno != EINTR { throw SystemError() }
    }
}

private func readSome(_ fd: Int32, _ buf: UnsafeMutableRawPointer) throws -> Int {
    while true {
        let n = read(fd, buf, chunk)
        if n >= 0 { return n }
        if errno != EINTR { throw SystemError() }
    }
}

private func hex(_ d: SHA256.Digest) -> String { d.map { String(format: "%02x", $0) }.joined() }

private func writeAll(_ fd: Int32, _ buf: UnsafeMutableRawPointer, _ n: Int) throws {
    var done = 0
    while done < n {
        let w = write(fd, buf + done, n - done)
        if w < 0 { if errno == EINTR { continue }; throw SystemError() }
        done += w
    }
}

/// Reads a file to the end and returns its SHA-256. While each piece is hashed and handed to the other jobs, the next
/// one is read. A piece is only reused when everything is done with it.
private func stream(_ fd: Int32, jobs: [(UnsafeMutableRawPointer, Int) throws -> Void] = [], tick: (Int) throws -> Void) throws -> String {
    var now = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
    var ahead = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
    defer { now.deallocate(); ahead.deallocate() }
    var h = SHA256()
    var n = try readSome(fd, now)
    while n > 0 {
        let buf = now, spare = ahead, size = n
        var next = 0
        try together([{ next = try readSome(fd, spare) },
                      { h.update(bufferPointer: UnsafeRawBufferPointer(start: buf, count: size)) }]
                     + jobs.map { job in { try job(buf, size) } })
        try tick(size)
        swap(&now, &ahead)
        n = next
    }
    return hex(h.finalize())
}

func readHash(_ path: String, tick: (Int) throws -> Void = { _ in }) throws -> String {
    let fd = try openFile(path, O_RDONLY)
    defer { close(fd) }
    return try stream(fd, tick: tick)
}

/// Where a copy of src should be saved at dst: dst itself, or NAME_2, NAME_3... when a different file
/// already has the name. already is true when an identical copy is there.
private func placeFor(_ src: String, _ dst: String, srcHash: inout String?) throws -> (path: String, already: Bool) {
    let ns = dst as NSString
    let ext = ns.pathExtension.isEmpty ? "" : "." + ns.pathExtension
    let root = ext.isEmpty ? dst : ns.deletingPathExtension
    for n in 1..<100 {
        let target = n == 1 ? dst : "\(root)_\(n)\(ext)"
        guard let size = fileSize(target) else { return (target, false) }
        if size == fileSize(src) {
            if srcHash == nil { srcHash = try readHash(src) }
            if try readHash(target) == srcHash { return (target, true) }
        }
    }
    throw ImportProblem(message: "Too many different files with this name are already there.")
}

/// Copies src to every path in dsts (say, the main drive and a backup drive) at the same time, reading the card only once.
/// Each copy goes to a temporary name, is flushed to its drive and read back from disk, and only then
/// gets its real name. If a different file already has the name, the copy is saved as NAME_2, NAME_3...
/// Returns, for each destination in order, (sha256 or "already there", path it was saved at).
func copyVerified(_ src: String, to dsts: [String], tick: @escaping (Step) throws -> Void = { _ in }) throws -> [(String, String)] {
    let names = Set(dsts.map(Claims.key))
    Claims.take(names)
    defer { Claims.release(names) }
    var srcHash: String?
    let places = try dsts.map { try placeFor(src, $0, srcHash: &srcHash) }
    let todo = places.filter { !$0.already }.map(\.path)
    if todo.isEmpty { return places.map { ("already there", $0.path) } }

    var tmps: [String] = []
    for target in todo {
        let dir = (target as NSString).deletingLastPathComponent
        try makeDirs(dir)
        tmps.append((dir as NSString).appendingPathComponent("." + (target as NSString).lastPathComponent + ".importing"))
    }
    unfinished.update { $0 += tmps }
    defer { tmps.forEach { unlink($0) }; unfinished.update { $0.removeAll(where: tmps.contains) } }     // gone by now if the copies got their real names

    let sum: String
    do {
        let s = try openFile(src, O_RDONLY)
        defer { close(s) }
        var outs: [Int32] = []
        defer { outs.forEach { close($0) } }
        for tmp in tmps { outs.append(try openFile(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0o644)) }
        sum = try stream(s, jobs: zip(outs, todo).map { d, target in
            { buf, n in
                let start = DispatchTime.now().uptimeNanoseconds
                try writeAll(d, buf, n)
                try tick(.wrote(to: target, bytes: n, seconds: Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9))
            }
        }, tick: { try tick(.copied($0)) })
        // make each drive write out its own cache too (fsync alone doesn't); some drives don't support it
        try together(outs.map { d in { if fcntl(d, F_FULLFSYNC) != 0 && fsync(d) != 0 { throw SystemError() } } })
    }
    var st = stat()
    let gotTimes = stat(src, &st) == 0
    let size = fileSize(src)
    try together(tmps.map { tmp in {
        if try fileSize(tmp) != size || readHash(tmp, tick: { try tick(.checked($0)) }) != sum {
            throw ImportProblem(message: "The copy didn’t match the card.")
        }
    } })
    for tmp in tmps {
        if gotTimes {
            var times = [st.st_atimespec, st.st_mtimespec]
            _ = utimensat(AT_FDCWD, tmp, &times, 0)
        }
    }
    // give each its real name, but never over a file that appeared meanwhile
    for (tmp, target) in zip(tmps, todo) where renamex_np(tmp, target, UInt32(RENAME_EXCL)) != 0 {
        let code = errno
        if code == EEXIST { throw ImportProblem(message: "A file with this name appeared during the copy.") }
        guard code == ENOTSUP || code == EINVAL else { throw SystemError(code) }
        // drives that can't do that, like exFAT: check, then rename
        if fileSize(target) != nil { throw ImportProblem(message: "A file with this name appeared during the copy.") }
        if rename(tmp, target) != 0 { throw SystemError() }
    }
    return places.map { ($0.already ? "already there" : sum, $0.path) }
}
