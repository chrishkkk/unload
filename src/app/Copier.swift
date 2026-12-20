import CryptoKit
import Foundation

// Copying a clip safely: SHA-256 while copying, a full flush to the drive, a read-back check from disk,
// and only then the real name. Nothing on the card is ever written to.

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

func readHash(_ path: String, tick: (Int) throws -> Void = { _ in }) throws -> String {
    let fd = try openFile(path, O_RDONLY)
    defer { close(fd) }
    let buf = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
    defer { buf.deallocate() }
    var h = SHA256()
    while true {
        let n = try readSome(fd, buf)
        if n == 0 { return hex(h.finalize()) }
        h.update(bufferPointer: UnsafeRawBufferPointer(start: buf, count: n))
        try tick(n)
    }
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

/// Copies src to every path in dsts (say, the main drive and a backup drive) reading the card only once.
/// Each copy goes to a temporary name, is flushed to its drive and read back from disk, and only then
/// gets its real name. If a different file already has the name, the copy is saved as NAME_2, NAME_3...
/// Returns, for each destination in order, (sha256 or "already there", path it was saved at).
func copyVerified(_ src: String, to dsts: [String], tick: (Int) throws -> Void = { _ in }) throws -> [(String, String)] {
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
    unfinished.set(tmps)
    defer { tmps.forEach { unlink($0) }; unfinished.set([]) }     // gone by now if the copies got their real names

    var h = SHA256()
    do {
        let s = try openFile(src, O_RDONLY)
        defer { close(s) }
        var outs: [Int32] = []
        defer { outs.forEach { close($0) } }
        for tmp in tmps { outs.append(try openFile(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0o644)) }
        let buf = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
        defer { buf.deallocate() }
        while true {
            let n = try readSome(s, buf)
            if n == 0 { break }
            h.update(bufferPointer: UnsafeRawBufferPointer(start: buf, count: n))
            for d in outs {
                var done = 0
                while done < n {
                    let w = write(d, buf + done, n - done)
                    if w < 0 { if errno == EINTR { continue }; throw SystemError() }
                    done += w
                }
            }
            try tick(n)
        }
        // make each drive write out its own cache too (fsync alone doesn't); some drives don't support it
        for d in outs where fcntl(d, F_FULLFSYNC) != 0 && fsync(d) != 0 { throw SystemError() }
    }
    let sum = hex(h.finalize())
    var st = stat()
    let gotTimes = stat(src, &st) == 0
    for tmp in tmps {
        let sizeMatches = fileSize(tmp) == fileSize(src)
        if try !sizeMatches || readHash(tmp, tick: tick) != sum {
            throw ImportProblem(message: "The copy didn’t match the card.")
        }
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
