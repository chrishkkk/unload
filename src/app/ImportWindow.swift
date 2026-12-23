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
    var card: String?, summary: String?, about: String?, seconds: Int?, projects: [String]?, prefix: String?, untitled: String?
    var recent: [Recent]?, current: Shoot?, thumbs: [Thumb]?
    var fraction: Double?, status: String?
    var ok: Bool?, title: String?, detail: String?, folder: String?, eject: String?, failed: [Failure]?, short: String?, next: String?, note: String?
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

    /// After a problem, with the card still in: import it again, into the same project.
    func retry(_ path: String) {
        send("retry", path)
        stopping = false
        m = Message(type: "progress", status: "Preparing…", title: "Trying Again", detail: URL(fileURLWithPath: path).lastPathComponent)
        screen = .progress
        onScreenChange()
    }

    func ejectAll() { ejectable.forEach(eject) }
}

/// The result at a glance: a green check or an orange exclamation mark on a soft circle of the same color.
struct ResultIcon: View {
    let ok: Bool
    var size: CGFloat = 52
    var body: some View {
        Circle().fill((ok ? Color.green : .orange).opacity(0.2)).frame(width: size, height: size)
            .overlay(Image(systemName: ok ? "checkmark" : "exclamationmark")
                .font(.system(size: size * 0.46, weight: size < 30 ? .bold : .semibold)).foregroundStyle(ok ? Color.good : .caution))
            .accessibilityElement().accessibilityLabel(ok ? "Done" : "Problem")
    }
}

struct Headline: View {
    let title: String, detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(detail).foregroundStyle(Color.dim).monospacedDigit().textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ContentView: View {
    @ObservedObject var model: Model
    @FocusState private var topicFocused: Bool
    var m: Message { model.m }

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
        let kind: Kind, name: String, title: String, note: String     // name: the folder; title: how it's shown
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
            let p = spoken(c.name)
            existing.append(Row(kind: .current, name: c.name, title: p.title,
                                note: ["This shoot", p.date, "\(c.cards) card\(c.cards == 1 ? "" : "s") so far"].compactMap { $0 }.joined(separator: " · ")))
        }
        for r in m.recent ?? [] where r.name != m.current?.name {
            let p = spoken(r.name)
            existing.append(Row(kind: .existing, name: r.name, title: p.title, note: p.date ?? ago(r.when).prefix(1).uppercased() + ago(r.when).dropFirst()))
        }
        let new = projectName(t), p = spoken(new)
        if t.isEmpty {
            out = Array(existing.prefix(m.current == nil ? 0 : 1))
            out.append(Row(kind: .new, name: new, title: "New project", note: [p.date, p.title].compactMap { $0 }.joined(separator: " · ")))
            out += existing.dropFirst(m.current == nil ? 0 : 1).prefix(4)
        } else {
            out.append(Row(kind: .new, name: new, title: p.title, note: ["New project", p.date].compactMap { $0 }.joined(separator: " · ")))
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
        let name = Text(m.card ?? "").font(.system(size: 20, weight: .bold)).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
        let summary = Text(m.summary ?? "").foregroundStyle(Color.dim).help(m.about ?? "")
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) { name.fixedSize(); Spacer(minLength: 12); summary.fixedSize() }
            VStack(alignment: .leading, spacing: 4) { name; summary }.frame(maxWidth: .infinity, alignment: .leading)
        }
        if let thumbs = m.thumbs, !thumbs.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(thumbs, id: \.self) { ThumbTile(thumb: $0) }
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.dim)
                TextField("Project", text: $model.topic, prompt: Text("Search, or name a new project"))
                    .labelsHidden().textFieldStyle(.plain).font(.system(size: 14)).focused($topicFocused)
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onSubmit { let r = rows; if r.indices.contains(model.selected) { choose(r[model.selected]) } }
            }
            .padding(.horizontal, 11).frame(height: 36)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(topicFocused ? Color.accentColor.opacity(0.7) : .secondary.opacity(0.4)))
            .contentShape(Rectangle()).onTapGesture { topicFocused = true }
            let list = rows
            VStack(spacing: 2) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, row in
                    let on = i == model.selected
                    HStack(spacing: 10) {
                        Image(systemName: row.kind == .new ? "plus" : "folder").font(.system(size: 15)).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                            Text(row.note).font(.system(size: 12)).lineLimit(1).foregroundStyle(on ? .white : Color.dim)
                        }
                        Spacer(minLength: 8)
                        Text(on ? "↩" : shortcutLabel(i, list)).font(.system(size: 13))
                            .foregroundStyle(on ? .white : Color.dim)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .background(on ? Color.selection : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { model.selected = i; choose(row) }
                    .help(row.name)
                    .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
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
            Text(model.touched || !model.countdown ? "" : "No answer? In \(model.left) s it goes to a new Untitled project.")
                .font(.system(size: 12)).foregroundStyle(Color.dim).monospacedDigit().fixedSize(horizontal: false, vertical: true)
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
        Headline(title: model.stopping ? "Stopping…" : m.title ?? "Importing…", detail: m.detail ?? "Keep the card and the destination drive connected.")
        if let f = m.fraction { ProgressView(value: min(max(f, 0), 1)) } else { ProgressView().progressViewStyle(.linear) }
        if let note = m.note {
            Label(note, systemImage: "tortoise").font(.callout).foregroundStyle(Color.caution)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack {
            Text(m.status ?? "").foregroundStyle(Color.dim).monospacedDigit()
            Spacer()
            Button("Stop") { model.stopping = true; model.send("stop") }
                .keyboardShortcut(.cancelAction).disabled(model.stopping)
        }
        .controlSize(.large)
    }

    var cardName: String { URL(fileURLWithPath: m.eject ?? "").lastPathComponent }

    /// Cards finished earlier in this session, each with its own Eject.
    var finishedList: some View {
        VStack(spacing: 0) {
            ForEach(model.finished) { f in
                HStack(spacing: 8) {
                    ResultIcon(ok: f.message.ok == true, size: 20)
                    (Text(f.card).fontWeight(.medium) + Text("  ") + Text(f.message.short ?? f.message.title ?? "").foregroundStyle(Color.dim))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    if let path = f.message.eject { ejectControl(path) }
                }
                .font(.callout).frame(minHeight: 30)
            }
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 5)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder func ejectControl(_ path: String) -> some View {
        switch model.ejects[path] ?? .idle {
        case .ejecting: ProgressView().controlSize(.small)
        case .done: Text("Ejected").foregroundStyle(Color.dim)
        case .failed(let why): ejectButton(path, "exclamationmark.circle", help: why).foregroundStyle(.red)
        case .idle:
            ejectButton(path, "eject", help: "Eject “\(URL(fileURLWithPath: path).lastPathComponent)”").foregroundStyle(Color.dim)
        }
    }
    func ejectButton(_ path: String, _ symbol: String, help: String) -> some View {
        Button { model.eject(path) } label: { Image(systemName: symbol).font(.system(size: 14)).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }

    /// Why the files weren't copied, when it's the same for all of them: said once, under the list.
    var sameReason: String? {
        let reasons = Set((m.failed ?? []).map(\.reason))
        return reasons.count == 1 ? reasons.first : nil
    }

    @ViewBuilder var finish: some View {
        HStack(alignment: .top, spacing: 16) {
            ResultIcon(ok: m.ok == true)
            Headline(title: m.title ?? "", detail: m.detail ?? "").frame(minHeight: 52)
        }
        if let failed = m.failed, !failed.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(failed, id: \.self) { f in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(f.name)
                            if sameReason == nil { Text(f.reason).font(.caption).foregroundStyle(Color.dim) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .frame(height: min(CGFloat(failed.count) * (sameReason == nil ? 38 : 23) + 18, 170))
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        if let next = m.next {
            Text([sameReason, next].compactMap { $0 }.joined(separator: " "))
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        switch model.ejects[m.eject ?? ""] ?? .idle {
        case .done:
            Label("“\(cardName)” was ejected. You can remove it now.", systemImage: "eject.circle.fill")
                .font(.callout).foregroundStyle(Color.dim).frame(maxWidth: .infinity, alignment: .leading)
        case .failed(let why):
            Label(why, systemImage: "exclamationmark.circle")
                .font(.callout).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
        default: EmptyView()
        }
        HStack {
            if let folder = m.folder {
                Button("Show in Finder") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: folder))     // the window stays, for Eject
                }
            }
            Spacer()
            // after a good import the next step is ejecting, so that's what Return does; after a problem it's trying again
            let left = model.ejectable, path = m.eject.flatMap { (model.ejects[$0] ?? .idle) == .done ? nil : $0 }
            let ejectNext = m.ok == true && (left.count > 1 || path != nil)
            Button(m.ok == true ? "Done" : "Close") { exit(0) }.keyboardShortcut(m.ok == true && !ejectNext ? .defaultAction : .cancelAction)
            if left.count > 1 {
                Button { model.ejectAll() } label: { Label("Eject All", systemImage: "eject") }
                    .keyboardShortcut(ejectNext ? .defaultAction : nil).help("Eject all \(left.count) cards")
            } else if let path {
                Button { model.eject(path) } label: {
                    Label(model.ejects[path] == .ejecting ? "Ejecting…" : "Eject", systemImage: "eject")
                }
                .keyboardShortcut(ejectNext ? .defaultAction : nil)
                .disabled(model.ejects[path] == .ejecting)
                .help("Eject “\(cardName)”")
            }
            if m.ok != true, let path { Button("Try Again") { model.retry(path) }.keyboardShortcut(.defaultAction) }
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
                Text((thumb.name as NSString).pathExtension.uppercased()).font(.caption2).foregroundStyle(Color.dim)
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
            "ask": #"{"type":"ask","card":"A003CDH3","summary":"14 clips · 86.2 GB","about":"9 MP4, 5 X-OCN · shot Dec 18, 2026","seconds":60,"prefix":"2026-12-18_","untitled":"2026-12-18_Untitled-A003CDH3","projects":["2026-12-18_Lakeside-Wedding","2026-12-10_Sneaker-Spec-Ad","2026-11-22_Night-Market-Short-Doc"],"recent":[{"name":"2026-12-18_Lakeside-Wedding","when":\#(Date().timeIntervalSince1970 - 2400)},{"name":"2026-12-10_Sneaker-Spec-Ad","when":\#(Date().timeIntervalSince1970 - 345600)},{"name":"2026-11-22_Night-Market-Short-Doc","when":\#(Date().timeIntervalSince1970 - 2300000)}],"current":{"name":"2026-12-18_Lakeside-Wedding","cards":2,"when":\#(Date().timeIntervalSince1970 - 2400)},"thumbs":[{"path":"/x/C0001.MP4","name":"C0001.MP4"},{"path":"/x/C0004.MP4","name":"C0004.MP4"},{"path":"/x/A003C001.MXF","name":"A003C001.MXF"},{"path":"/x/A003C003.MXF","name":"A003C003.MXF"},{"path":"/x/C0009.MP4","name":"C0009.MP4"},{"path":"/x/C0012.MP4","name":"C0012.MP4"}]}"#,
            "progress": #"{"type":"progress","title":"About 2 minutes left","detail":"A001 to Lakeside Wedding","fraction":0.42,"status":"Copying 12 of 28 files · 612 MB/s"}"#,
            "slow": #"{"type":"progress","title":"About 4 minutes left","detail":"A001 to Lakeside Wedding","fraction":0.42,"status":"Copying 3 of 8 files · 41 MB/s","note":"“External SSD” is writing slowly, about 41 MB/s. Every file is still checked; it just takes longer."}"#,
            "done": #"{"type":"finish","ok":true,"title":"A001 is safe to format","detail":"8 clips and 20 photos were copied to “External SSD” and “Backup SSD” and checked.","folder":"/tmp","eject":"/Volumes/A001","card":"A001","short":"8 clips and 20 photos copied and checked"}"#,
            "failed": #"{"type":"finish","ok":false,"title":"Don’t format A001 yet","detail":"2 files weren’t copied. 6 clips were copied and checked.","next":"Connect the card again and Unload copies just what’s missing.","folder":"/tmp","card":"A001","short":"2 files not copied","failed":[{"name":"C0007.MP4","reason":"The card was disconnected."},{"name":"C0008.MP4","reason":"The card was disconnected."}]}"#]
        guard let sample = samples[demo].flatMap(decode) else {
            print("Unknown screen “\(demo)”. Try: welcome, ready, settings, projects, folders, cameras, apps, advanced, \(samples.keys.sorted().joined(separator: ", "))")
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
