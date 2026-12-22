import AppKit
import SwiftUI

struct Sheet: ViewModifier {
    let title: String
    @Environment(\.dismiss) var dismiss
    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.headline).padding(.top, 18)
            content.formStyle(.grouped).scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).controlSize(.large)
            }
            .padding(.horizontal, 20).padding(.bottom, 18)
        }
    }
}

/// The Finder's own folder icon.
let folderIcon = NSWorkspace.shared.icon(for: .folder)

struct FolderRow: View {
    let name: String, tag: String?, level: Int
    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: folderIcon).resizable().frame(width: 20, height: 20)
            Text(name.isEmpty ? "Untitled" : name).lineLimit(1)
            if let tag {
                Text(tag).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
        }
        .padding(.leading, CGFloat(level) * 24)
    }
}

struct FolderPreview: View {
    @ObservedObject var s: Settings
    /// How many rows the preview shows, so the Settings window can fit them without empty space.
    static func rows(_ s: Settings) -> Int {
        let ids = [nil] + s.folders.map { Optional($0.id) }
        let dated = s.dayFolders ? ids.filter { FolderPreview(s: s).tag($0) != nil }.count : 0
        return ids.count + dated
    }
    /// What goes in a folder (nil: the project folder itself, which gets every kind with no folder of its own).
    func tag(_ id: UUID?) -> String? {
        let kinds = Folder.Kind.allCases.filter { s.folder($0)?.id == id }.map(\.title)
        guard let first = kinds.first else { return nil }
        let rest = kinds.dropFirst().map { $0.lowercased() }
        return ([first] + rest).joined(separator: rest.count > 1 ? ", " : " and ")
    }
    /// The tag, unless the folder's name already says it ("Video" in Video).
    func shownTag(_ f: Folder) -> String? {
        guard let t = tag(f.id) else { return nil }
        return t.caseInsensitiveCompare(Settings.clean(f.name)) == .orderedSame ? nil : t
    }
    /// Media with no folder of its own, in words. The project folder isn't tagged for it: that looked like the tag had moved.
    var loose: String? {
        tag(nil).map { "\($0) will go in the project folder. To change that, tag a folder in Edit Folders." }
    }
    /// Where clips go gets a dated folder for each shoot day when that's on.
    @ViewBuilder func days(_ id: UUID?, level: Int) -> some View {
        if s.dayFolders && tag(id) != nil {
            FolderRow(name: Settings.dayExample(s.dateFormat), tag: "One per shoot day", level: level)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FolderRow(name: Settings.example(s.dateFormat), tag: nil, level: 0)
            days(nil, level: 1)
            ForEach(s.folders) { f in
                FolderRow(name: Settings.clean(f.name), tag: shownTag(f), level: 1)
                days(f.id, level: 2)
            }
            if let loose {
                Text(loose).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

/// A folder, the drive it's on and its free space, with a Change… button.
struct PlaceRow: View {
    let name: String, place: Settings.Place, path: String, change: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: place.icon).resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(place.title).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Text(place.detail).font(.callout).foregroundStyle(place.warning ? Color.caution : .secondary).lineLimit(2)
            }
            .help(path.isEmpty ? "" : pretty(path))
            Spacer()
            Button("Change…", action: change)
        }
    }
}

struct SettingsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general, projects, cameras, apps, advanced
        var id: String { rawValue }
        var title: String { self == .apps ? "Editing Apps" : rawValue.capitalized }
    }
    @ObservedObject var s: Settings
    @State var tab = Tab.general
    @State var editingFolders = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, t in
                    Button { tab = t } label: {
                        Text(t.title).fontWeight(.medium).padding(.horizontal, 13).padding(.vertical, 7)
                            .background(tab == t ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                    .accessibilityAddTraits(tab == t ? .isSelected : [])
                }
            }
            .padding(.top, 14)
            Form {
                if let problem = s.problem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                }
                if let v = s.update {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.down.circle.fill").font(.system(size: 26)).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Unload \(v) is available").font(.headline)
                                Text("You have \(version). Download it and drag it into Applications.").foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Download") { Updates.download() }.buttonStyle(.borderedProminent)
                        }
                        .padding(.vertical, 2)
                    }
                }
                switch tab {
                case .general: general
                case .projects: projects
                case .cameras: cameras
                case .apps: apps
                case .advanced: AdvancedSections(s: s)
                }
            }
            .formStyle(.grouped)
            // as tall as the tab's rows; it scrolls when they don't fit on the screen
            .frame(maxHeight: (NSScreen.main?.visibleFrame.height ?? 900) - 140)
            .fixedSize(horizontal: false, vertical: true)
            Text("Unload never deletes or formats anything on your cards.")
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 18)
        }
        .frame(width: 560)
        .sheet(isPresented: $editingFolders) { FoldersSheet(s: s) }
    }

    @ViewBuilder var general: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatic Import").font(.headline)
                    Text(s.agentOn ? "On. Connect a camera card and Unload starts by itself."
                                   : "Off. Connecting a card won’t do anything.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("Automatic Import", isOn: s.autoStart).labelsHidden().toggleStyle(.switch)
            }
            .padding(.vertical, 4)
            if let e = s.agentError { Text(e).font(.callout).foregroundStyle(.red) }
        }

        Section {
            PlaceRow(name: "Projects go to", place: s.place, path: s.destination) { s.chooseDestination() }
            Toggle(isOn: s.backupOn) {
                Text("Back up to a second drive")
                Text("Everything is copied to both drives at once, and both copies are checked.")
            }
            if !s.backup.isEmpty {
                PlaceRow(name: "Backup goes to", place: s.backupPlace, path: s.backup) { s.chooseBackup() }
            }
        }
        Section {
            Picker(selection: $s.shootHours) {
                ForEach(Settings.shootChoices, id: \.0) { Text($0.1).tag($0.0) }
            } label: {
                Text("Suggest the last project for")
                Text("The next card of the same shoot goes in with one press of Return.")
            }
            Picker(selection: $s.autoSeconds) {
                ForEach(Settings.waitChoices, id: \.0) { Text($0.1).tag($0.0) }
            } label: {
                Text("If you don’t answer")
                Text("The card goes into a new “Untitled” project, so nothing is missed.")
            }
        }
    }

    @ViewBuilder var projects: some View {
        Section {
            Picker(selection: $s.dateFormat) {
                ForEach(Settings.dateFormats, id: \.self) { Text(Settings.pattern($0)).tag($0) }
            } label: {
                Text("Folder name")
                Text("“My-Project” is the name you type when a card is connected.")
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Each new project looks like this:")
                    Spacer()
                    Button("Edit Folders…") { editingFolders = true }
                }
                FolderPreview(s: s)
            }
            Toggle(isOn: $s.dayFolders) {
                Text("Separate folder for each shoot day")
                Text("Media shot on different days goes in its own dated folder.")
            }
        }
    }

    @ViewBuilder var cameras: some View {
        Section {
            ForEach(s.cameras) { cam in
                Toggle(isOn: s.camera(cam.id)) { Text(cam.name); Text(cam.about) }
            }
        } footer: {
            Text("Unload only reacts to drives that look like a card from one of these. You can add your own camera in config.json; see the README.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Section {
            Toggle(isOn: $s.copyExtras) {
                Text("Copy metadata and proxies")
                Text("Camera XML, drone GPS logs and low-res proxies are copied next to each clip.")
            }
        }
    }

    @ViewBuilder var apps: some View {
        Section {
            Toggle(isOn: $s.resolveProject) {
                Text("Add clips to DaVinci Resolve")
                Text(s.resolveInstalled
                     ? "Opens a Resolve project with the same name, with clips sorted into bins and proxies linked."
                     : "DaVinci Resolve isn’t installed on this Mac.")
            }
            .disabled(!s.resolveInstalled && !s.resolveProject)
            Toggle(isOn: $s.lightroom) {
                Text("Open photos in Lightroom")
                Text(s.lightroomName.map { "\($0) opens with the new photos, ready to add with one click." }
                     ?? "Lightroom isn’t installed on this Mac.")
            }
            .disabled(s.lightroomName == nil && !s.lightroom)
        }
    }
}

struct FoldersSheet: View {
    @ObservedObject var s: Settings
    @FocusState var editing: UUID?
    // Bindings by id, never by position, so removing a row while its name is being typed can't crash.
    func name(_ id: UUID) -> Binding<String> {
        Binding(get: { s.folders.first { $0.id == id }?.name ?? "" },
                set: { v in if let i = s.folders.firstIndex(where: { $0.id == id }) { s.folders[i].name = v } })
    }
    func kind(_ id: UUID) -> Binding<Folder.Kind?> {
        Binding(get: { s.folders.first { $0.id == id }?.kind }, set: { s.setKind($0, for: id) })
    }
    var row: (Folder) -> AnyView {
        { f in AnyView(
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).help("Drag to reorder")
                Image(nsImage: folderIcon).resizable().frame(width: 20, height: 20)
                TextField("Folder name", text: name(f.id), prompt: Text("Folder name")).labelsHidden().textFieldStyle(.plain)
                    .focused($editing, equals: f.id)
                Picker("Holds", selection: kind(f.id)) {
                    Text("No Tag").tag(Folder.Kind?.none)
                    Divider()
                    ForEach(Folder.Kind.allCases) { Text($0.title).tag(Optional($0)) }
                }
                .labelsHidden().fixedSize().help("What goes in this folder")
                Button {
                    editing = nil
                    s.removeFolder(f.id)
                } label: { Image(systemName: "minus.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove this folder")
            }
            .padding(.vertical, 5))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Folders Inside Each New Project").font(.headline).padding(.top, 14)
            VStack(spacing: 0) {
                List {
                    ForEach(s.folders) { row($0) }
                        .onMove { s.move($0, $1) }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .frame(height: min(CGFloat(max(s.folders.count, 1)) * 43 + 6, 344))
                Divider().padding(.horizontal, 10)
                Button {
                    let f = Folder(name: s.numbered && !s.folders.isEmpty ? String(format: "%02d_New-Folder", s.folders.count + 1) : "New Folder")
                    s.folders.append(f)
                    DispatchQueue.main.async { editing = f.id }
                } label: { Label("Add Folder", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading) }
                    .buttonStyle(.borderless).padding(.horizontal, 14).padding(.vertical, 10)
            }
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text("Drag folders to change their order. Tag a folder to choose what goes in it; anything without a folder goes in the project folder itself. Projects you’ve already made aren’t changed.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 20)
        .modifier(Sheet(title: "Project Folders"))
        .frame(width: 500, height: min(CGFloat(max(s.folders.count, 1)) * 43 + 6, 344) + 240)
        .onAppear { DispatchQueue.main.async { editing = nil } }
    }
}

struct AdvancedSections: View {
    @ObservedObject var s: Settings
    @State var checking: String?
    var body: some View {
        Section {
            Stepper(value: $s.spareGB, in: 0...1000) {
                Text("Keep \(s.spareGB) GB free")
                Text("Unload won’t fill your drive past this.")
            }
        }
        Section {
            LabeledContent {
                HStack {
                    if !s.logFolder.isEmpty { Button("Reset") { s.logFolder = "" } }
                    Button("Choose…") {
                        if let p = s.pickFolder(s.logFolder, message: "Choose where import logs should go.") { s.logFolder = p }
                    }
                }
            } label: {
                Text("Import logs")
                Text(s.logFolder.isEmpty ? "Saved inside each project folder" : pretty(s.logFolder))
                    .lineLimit(1).truncationMode(.middle).help(s.logFolder)
            }
        } footer: {
            Text("A spreadsheet (CSV) of every clip copied, with its checksum.").font(.callout).foregroundStyle(.secondary)
        }
        Section {
            LabeledContent {
                Button("Open") { NSWorkspace.shared.open(logFile) }
                    .disabled(!FileManager.default.fileExists(atPath: logFile.path))
            } label: {
                Text("Activity log")
                Text("What Unload did and when. Useful if something goes wrong.")
            }
            LabeledContent {
                Button("Check for Updates") {
                    checking = "Checking…"
                    Updates.latest { v in
                        DispatchQueue.main.async {
                            if let v, Updates.isNewer(v, than: version) { s.update = v; checking = "Unload \(v) is available." }
                            else { checking = v == nil ? "Couldn’t reach GitHub. Check your connection." : "You’re up to date." }
                        }
                    }
                }
                .disabled(checking == "Checking…")
            } label: {
                Text("Version \(version)")
                if let checking { Text(checking) }
            }
        }
    }
}
