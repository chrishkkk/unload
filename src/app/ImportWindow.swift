import AppKit
import AVFoundation
import ImageIO
import SwiftUI

// The pop-up shown during an import (--ui). The importer drives it with one JSON message per line
// on stdin; the window answers with JSON lines on stdout. See docs/ARCHITECTURE.md.

struct Failure: Decodable, Hashable { let name: String; let reason: String }
struct Recent: Decodable, Hashable { let name: String; let when: Double }
struct Shoot: Decodable { let name: String; let cards: Int; let when: Double }
struct Thumb: Decodable, Hashable { let path: String; let name: String }
struct Message: Decodable {
    let type: String
    var card: String?, summary: String?, seconds: Int?, projects: [String]?, prefix: String?, untitled: String?
    var recent: [Recent]?, current: Shoot?, thumbs: [Thumb]?, more: Int?
    var fraction: Double?, status: String?
    var ok: Bool?, title: String?, detail: String?, folder: String?, eject: String?, failed: [Failure]?, short: String?
}

/// A card finished earlier in this session, shown as one line at the top of the window.
struct Finished: Identifiable {
    let id = UUID()
    let message: Message
    var card: String { message.card ?? URL(fileURLWithPath: message.eject ?? "").lastPathComponent }
}

final class Model: ObservableObject {
    enum Screen { case blank, ask, progress, finish }
    enum Eject: Equatable { case idle, ejecting, done, failed(String) }
    @Published var screen = Screen.blank
    @Published var m = Message(type: "")
    @Published var topic = ""
    @Published var selected = 0
    @Published var left = 60
    @Published var countdown = true
    @Published var touched = false
    @Published var stopping = false
    @Published var ejects: [String: Eject] = [:]      // card path -> eject state
    @Published var finished: [Finished] = []          // earlier cards in this session
    var onScreenChange: () -> Void = {}

    func receive(_ new: Message) {
        if screen == .finish && m.type == "finish" && new.type != "finish" {
            finished.append(Finished(message: m))       // the next card: keep this one's result as a line at the top
        }
        m = new
        switch new.type {
        case "ask":
            screen = .ask; left = new.seconds ?? 60; countdown = left > 0
            topic = ""; selected = 0; touched = false; stopping = false
        case "progress": screen = .progress
        case "finish": screen = .finish
        default: return
        }
        onScreenChange()
    }
    func send(_ action: String, _ value: String = "") {
        let d = try! JSONSerialization.data(withJSONObject: ["action": action, "value": value])
        try? FileHandle.standardOutput.write(contentsOf: d + Data("\n".utf8))
    }
    func answer(_ action: String, _ value: String = "") {
        guard screen == .ask else { return }
        send(action, value)
        if action == "skip" {
            guard let last = finished.popLast() else { exit(0) }
            m = last.message                            // back to the last card's result
            screen = .finish
            onScreenChange()
            return
        }
        m = Message(type: "progress", status: "Preparing…")
        screen = .progress
        onScreenChange()
    }
    func tick() {
        guard screen == .ask, countdown, !touched else { return }
        left -= 1
        if left <= 0 { answer("timeout") }
    }
    /// Cards in this session that can still be ejected, oldest first.
    var ejectable: [String] {
        (finished.map(\.message) + (screen == .finish ? [m] : [])).compactMap(\.eject)
            .filter { ejects[$0] != .done && ejects[$0] != .ejecting }
    }

    func eject(_ path: String) {
        guard ejects[path] != .ejecting else { return }
        ejects[path] = .ejecting
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = false
            for attempt in 0..<3 {               // Spotlight often holds a fresh card for a moment
                if !FileManager.default.fileExists(atPath: path) { ok = true; break }
                if (try? NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: path))) != nil { ok = true; break }
                if attempt < 2 { Thread.sleep(forTimeInterval: 1.5) }
            }
            DispatchQueue.main.async {
                self.ejects[path] = ok ? .done : .failed("Couldn’t eject. Quit any app that’s using the card, then try again.")
            }
        }
    }

    func ejectAll() { ejectable.forEach(eject) }
}

struct Header: View {
    let image: AnyView, title: String, detail: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            image.frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        }
    }
}

struct FlexibleButtons: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)     // buttonSizing needs the macOS 26 SDK (Xcode 26)
        if #available(macOS 26, *) { content.buttonSizing(.flexible) } else { content }
        #else
        content
        #endif
    }
}

struct ContentView: View {
    @ObservedObject var model: Model
    @FocusState private var topicFocused: Bool
    var m: Message { model.m }
    var appIcon: AnyView { AnyView(Image(nsImage: NSApp.applicationIconImage).resizable()) }
    func symbol(_ name: String, _ color: Color) -> AnyView {
        AnyView(Image(systemName: name).resizable().scaledToFit().symbolRenderingMode(.palette)
            .foregroundStyle(color == .green ? .white : .black, color).padding(5))
    }

    var body: some View {
        VStack(spacing: 18) {
            if !model.finished.isEmpty { finishedList }
            switch model.screen {
            case .blank: EmptyView()
            case .ask: ask
            case .progress: progress
            case .finish: finish
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 8)
        .frame(width: 470)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The same name the importer (Importer.folderName) will give the folder: "morning coffee" -> "2026-12-18_Morning-Coffee"
    func projectName(_ topic: String) -> String {
        let words = topic.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .matches(of: #/[\w.]+/#).map { String($0.output) }
        let slug = String(words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "-").prefix(80))
            .trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
        if slug.isEmpty { return m.untitled ?? "Untitled" }
        if slug.prefixMatch(of: #/\d{2,4}[-_.]?\d\d[-_.]?\d{2,4}/#) != nil { return slug }
        return (m.prefix ?? "") + slug
    }

    /// One choice in the project list.
    struct Row: Identifiable {
        enum Kind { case current, new, existing }
        let kind: Kind, name: String, note: String
        var id: String { "\(kind)-\(name)" }
    }

    static let ago: RelativeDateTimeFormatter = { let f = RelativeDateTimeFormatter(); f.unitsStyle = .short; return f }()
    func ago(_ t: Double) -> String {
        let when = Date(timeIntervalSince1970: t)
        if Date().timeIntervalSince(when) < 60 { return "just now" }
        return ContentView.ago.localizedString(for: when, relativeTo: Date())
    }

    /// With nothing typed: the current shoot first, then a new project, then recent projects.
    /// With a name typed: that new project first (so Return never lands in an old project by accident), then matches.
    var rows: [Row] {
        let t = model.topic.trimmingCharacters(in: .whitespaces)
        var out: [Row] = []
        var existing: [Row] = []
        if let c = m.current {
            existing.append(Row(kind: .current, name: c.name, note: "This shoot · \(c.cards) card\(c.cards == 1 ? "" : "s") imported \(ago(c.when))"))
        }
        for r in m.recent ?? [] where r.name != m.current?.name {
            existing.append(Row(kind: .existing, name: r.name, note: ago(r.when).prefix(1).uppercased() + ago(r.when).dropFirst()))
        }
        if t.isEmpty {
            out = Array(existing.prefix(m.current == nil ? 0 : 1))
            out.append(Row(kind: .new, name: projectName(""), note: "New project"))
            out += existing.dropFirst(m.current == nil ? 0 : 1).prefix(4)
        } else {
            out.append(Row(kind: .new, name: projectName(t), note: "New project"))
            let key = t.lowercased().replacingOccurrences(of: " ", with: "-")
            out += existing.filter { $0.name.lowercased().contains(key) || $0.name.lowercased().contains(t.lowercased()) }.prefix(5)
        }
        return out
    }

    func choose(_ row: Row) {
        row.kind == .new ? model.answer("new", model.topic) : model.answer("existing", row.name)
    }

    func move(_ by: Int) {
        let n = rows.count
        guard n > 0 else { return }
        model.touched = true
        model.selected = (model.selected + by + n) % n
    }

    @ViewBuilder var ask: some View {
        Header(image: appIcon, title: "Import “\(m.card ?? "")”?", detail: m.summary ?? "")
        if let thumbs = m.thumbs, !thumbs.isEmpty {
            HStack(spacing: 5) {
                ForEach(thumbs, id: \.self) { ThumbTile(thumb: $0) }
                if let more = m.more, more > 0 {
                    Color.clear.aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity)
                        .overlay(Text("+\(more)").font(.callout).foregroundStyle(.secondary))
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                // always six slots, so a card with few clips doesn't get giant thumbnails
                ForEach(0..<max(0, 6 - thumbs.count - ((m.more ?? 0) > 0 ? 1 : 0)), id: \.self) { _ in
                    Color.clear.aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: .infinity)
                }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            TextField("Project", text: $model.topic, prompt: Text("Search projects or type a new name"))
                .labelsHidden().textFieldStyle(.roundedBorder).controlSize(.large).focused($topicFocused)
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onSubmit { let r = rows; if r.indices.contains(model.selected) { choose(r[model.selected]) } }
            let list = rows
            VStack(spacing: 2) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, row in
                    let on = i == model.selected
                    HStack(spacing: 10) {
                        Image(systemName: row.kind == .new ? "folder.badge.plus" : row.kind == .current ? "film.stack" : "folder")
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name).lineLimit(1).truncationMode(.middle)
                            Text(row.note).font(.caption).foregroundStyle(on ? Color.white.opacity(0.85) : .secondary)
                        }
                        Spacer(minLength: 8)
                        Text(on ? "↩" : shortcutLabel(i, list)).font(.caption.monospaced())
                            .foregroundStyle(on ? Color.white.opacity(0.85) : .secondary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { model.selected = i; choose(row) }
                }
            }
        }
        .background {       // ⌘1–⌘5 pick a project shown in the list
            ForEach(1...5, id: \.self) { n in
                Button("") { let list = rows; if let i = existingIndex(n, list) { choose(list[i]) } }
                    .keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: .command)
                    .opacity(0).accessibilityHidden(true)
            }
        }
        .onChange(of: model.topic) { model.touched = true; model.selected = 0 }
        .onAppear { topicFocused = true }
        HStack {
            Text(model.touched || !model.countdown ? "" : "Imports to a new Untitled project in \(model.left) s")
                .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Button("Skip") { model.answer("skip") }.keyboardShortcut(.cancelAction)
            Button("Import") { let r = rows; if r.indices.contains(model.selected) { choose(r[model.selected]) } }
                .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
    }

    /// The nth existing project in the list (for ⌘n), and its label.
    func existingIndex(_ n: Int, _ list: [Row]) -> Int? {
        let idx = list.indices.filter { list[$0].kind != .new }
        return idx.count >= n ? idx[n - 1] : nil
    }
    func shortcutLabel(_ i: Int, _ list: [Row]) -> String {
        guard let n = (1...5).first(where: { existingIndex($0, list) == i }) else { return "" }
        return "⌘\(n)"
    }

    @ViewBuilder var progress: some View {
        Header(image: appIcon, title: m.title ?? "Importing…", detail: m.detail ?? "Keep the card and the destination drive connected.")
        VStack(alignment: .leading, spacing: 6) {
            if let f = m.fraction { ProgressView(value: min(max(f, 0), 1)) } else { ProgressView().progressViewStyle(.linear) }
            Text(model.stopping ? "Stopping…" : m.status ?? "").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
        }
        HStack {
            Spacer()
            Button("Stop") { model.stopping = true; model.send("stop") }
                .keyboardShortcut(.cancelAction).disabled(model.stopping)
        }
        .controlSize(.large)
    }

    var cardName: String { URL(fileURLWithPath: m.eject ?? "").lastPathComponent }

    /// Cards finished earlier in this session, each with its own Eject.
    var finishedList: some View {
        VStack(spacing: 6) {
            ForEach(model.finished) { f in
                HStack(spacing: 8) {
                    Image(systemName: f.message.ok == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(f.message.ok == true ? .green : .yellow)
                    (Text(f.card).fontWeight(.medium) + Text("  ") + Text(f.message.short ?? f.message.title ?? "").foregroundStyle(.secondary))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    if let path = f.message.eject { ejectControl(path) }
                }
                .font(.callout)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder func ejectControl(_ path: String) -> some View {
        switch model.ejects[path] ?? .idle {
        case .ejecting: ProgressView().controlSize(.small)
        case .done: Text("Ejected").foregroundStyle(.secondary)
        case .failed(let why): Image(systemName: "exclamationmark.circle").foregroundStyle(.red).help(why)
            .onTapGesture { model.eject(path) }
        case .idle:
            Button { model.eject(path) } label: { Image(systemName: "eject") }
                .buttonStyle(.borderless).help("Eject “\(URL(fileURLWithPath: path).lastPathComponent)”")
        }
    }

    @ViewBuilder var finish: some View {
        Header(image: m.ok == true ? symbol("checkmark.circle.fill", .green) : symbol("exclamationmark.triangle.fill", .yellow),
               title: m.title ?? "", detail: m.detail ?? "")
        if let failed = m.failed, !failed.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(failed, id: \.self) { f in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.name).font(.callout)
                            Text(f.reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .frame(height: min(CGFloat(failed.count) * 42 + 16, 170))
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        switch model.ejects[m.eject ?? ""] ?? .idle {
        case .done:
            Label("“\(cardName)” was ejected. You can remove it now.", systemImage: "eject.circle.fill")
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        case .failed(let why):
            Label(why, systemImage: "exclamationmark.circle")
                .font(.callout).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
        default: EmptyView()
        }
        HStack {
            if let folder = m.folder {
                Button("Show in Finder") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: folder))
                    exit(0)
                }
            }
            Spacer()
            let left = model.ejectable
            if left.count > 1 {
                Button { model.ejectAll() } label: { Label("Eject All", systemImage: "eject") }
                    .help("Eject all \(left.count) cards")
            } else if let path = m.eject, (model.ejects[path] ?? .idle) != .done {
                Button { model.eject(path) } label: {
                    Label(model.ejects[path] == .ejecting ? "Ejecting…" : "Eject", systemImage: "eject")
                }
                .disabled(model.ejects[path] == .ejecting)
                .help("Eject “\(cardName)”")
            }
            Button("Done") { exit(0) }.keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
    }
}

/// The first frame of a clip, with its length, or a photo. Formats macOS can't decode (MXF, BRAW, R3D) show their type instead.
struct ThumbTile: View {
    let thumb: Thumb
    @State private var image: CGImage?
    @State private var length = ""
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Text((thumb.name as NSString).pathExtension.uppercased()).font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !length.isEmpty {
                Text(length).font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 4).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 3)).padding(3)
            }
        }
        .frame(maxWidth: .infinity).aspectRatio(16 / 9, contentMode: .fit)
        .background(.quaternary.opacity(0.6))
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .help(thumb.name)
        .task {
            let url = URL(fileURLWithPath: thumb.path)
            let e = "." + url.pathExtension.lowercased()
            if Presets.raw.contains(e) || [".jpg", ".jpeg", ".heic", ".heif", ".hif"].contains(e) {
                // photos: the camera's embedded preview when there is one (fast, even for RAW)
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 320,
                                                kCGImageSourceCreateThumbnailWithTransform: true]
                image = await Task.detached {
                    CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
                }.value
                return
            }
            let asset = AVURLAsset(url: url)
            if let d = try? await asset.load(.duration), d.seconds.isFinite, d.seconds > 0 {
                let s = Int(d.seconds.rounded())
                length = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
            }
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 320, height: 180)
            image = try? await gen.image(at: .zero).image
        }
    }
}

final class WindowController: NSObject, NSWindowDelegate {
    let model = Model()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 200),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
    var shown = false
    func start() {
        let host = NSHostingController(rootView: ContentView(model: model))
        host.sizingOptions = [.preferredContentSize]
        window.contentViewController = host
        window.title = "Unload"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.delegate = self
        model.onScreenChange = { [weak self] in self?.update() }
        let t = Timer(timeInterval: 1, repeats: true) { [model] _ in model.tick() }
        RunLoop.main.add(t, forMode: .common)
    }
    func update() {
        window.standardWindowButton(.closeButton)?.isEnabled = model.screen != .progress
        if !shown {
            shown = true
            DispatchQueue.main.async { [self] in
                window.layoutIfNeeded()
                window.center()
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        } else if model.screen == .finish || model.screen == .ask {     // a result, or the next card's question
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.orderFrontRegardless()
        }
    }
    func windowShouldClose(_ w: NSWindow) -> Bool {
        if model.screen == .ask { model.send("skip"); exit(0) }     // closing skips this card and ends the session
        if model.screen == .finish { exit(0) }
        return false
    }
}

func decode(_ s: String) -> Message? { try? JSONDecoder().decode(Message.self, from: Data(s.utf8)) }

func runUI(demo: String?) {
    let app = NSApplication.shared
    app.setActivationPolicy(demo == nil ? .accessory : .regular)
    makeMenu(withAppMenu: false)
    let c = WindowController()
    c.start()
    if let demo {
        let samples = [
            "ask": #"{"type":"ask","card":"A003CDH3","summary":"14 new clips · 86.2 GB · 9 MP4, 5 X-OCN · shot Dec 18, 2026","seconds":60,"prefix":"2026-12-18_","untitled":"2026-12-18_Untitled-A003CDH3","projects":["2026-12-18_Lakeside-Wedding","2026-12-10_Sneaker-Spec-Ad","2026-11-22_Night-Market-Short-Doc"],"recent":[{"name":"2026-12-18_Lakeside-Wedding","when":\#(Date().timeIntervalSince1970 - 2400)},{"name":"2026-12-10_Sneaker-Spec-Ad","when":\#(Date().timeIntervalSince1970 - 345600)},{"name":"2026-11-22_Night-Market-Short-Doc","when":\#(Date().timeIntervalSince1970 - 2300000)}],"current":{"name":"2026-12-18_Lakeside-Wedding","cards":2,"when":\#(Date().timeIntervalSince1970 - 2400)},"thumbs":[{"path":"/x/C0001.MP4","name":"C0001.MP4"},{"path":"/x/C0004.MP4","name":"C0004.MP4"},{"path":"/x/A003C001.MXF","name":"A003C001.MXF"},{"path":"/x/A003C003.MXF","name":"A003C003.MXF"},{"path":"/x/C0009.MP4","name":"C0009.MP4"}],"more":9}"#,
            "progress": #"{"type":"progress","title":"Importing 8 Clips and 20 Photos","detail":"2026-12-18_Lakeside-Wedding","fraction":0.42,"status":"12 of 28 · 412 MB/s · about 3 minutes left"}"#,
            "done": #"{"type":"finish","ok":true,"title":"Import Complete","detail":"8 clips and 20 photos were copied to “External SSD” and “Backup SSD” and checked. It’s safe to eject “A001”.","folder":"/tmp","eject":"/Volumes/A001","card":"A001","short":"8 clips and 20 photos copied and checked"}"#,
            "failed": #"{"type":"finish","ok":false,"title":"Some Files Weren’t Copied","detail":"Don’t format “A001” yet. 6 clips were copied and checked. To copy the rest, connect the card again.","folder":"/tmp","eject":"/Volumes/A001","card":"A001","short":"2 files not copied","failed":[{"name":"C0007.MP4","reason":"The card was disconnected."},{"name":"C0008.MP4","reason":"The card was disconnected."}]}"#]
        guard let sample = samples[demo].flatMap(decode) else {
            print("Unknown screen “\(demo)”. Try: welcome, ready, settings, folders, cameras, advanced, \(samples.keys.sorted().joined(separator: ", "))")
            exit(2)
        }
        c.model.receive(sample)
        DispatchQueue.main.asyncAfter(deadline: .now() + 240) { exit(0) }
    } else {
        Thread.detachNewThread {
            while let line = readLine() {
                if let msg = decode(line) { DispatchQueue.main.async { c.model.receive(msg) } }
            }
            DispatchQueue.main.async { if c.model.screen != .finish { exit(0) } }   // the importer has gone
        }
    }
    withExtendedLifetime(c) { app.run() }
}
