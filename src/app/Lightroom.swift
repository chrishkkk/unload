import AppKit

// Hands the new photos to Lightroom. Lightroom can't be scripted, so Unload opens it with exactly the
// new photos: Lightroom shows them ready to add, and one click brings them in.

enum Lightroom {
    /// Lightroom Classic first, then Lightroom (the cloud version).
    static let bundleIDs = ["com.adobe.LightroomClassicCC7", "com.adobe.lightroomCC"]

    static var app: URL? {
        bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }

    static var installed: Bool { app != nil }

    static var name: String {
        app.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? "Lightroom"
    }

    static func open(_ photos: [String]) throws {
        guard let app else { throw ImportProblem(message: "Lightroom isn’t installed.") }
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        NSWorkspace.shared.open(photos.map { URL(fileURLWithPath: $0) }, withApplicationAt: app,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            failure = error
            done.signal()
        }
        _ = done.wait(timeout: .now() + 60)
        if let failure { throw failure }
    }
}
