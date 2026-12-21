import AppKit
import SwiftUI

// The app's window: welcome and setup on first launch, then Settings.

struct RootView: View {
    enum Step { case welcome, ready, settings }
    @ObservedObject var s: Settings
    @State var step: Step
    let tab: SettingsView.Tab, editingFolders: Bool

    var body: some View {
        Group {
            switch step {
            case .welcome: WelcomeView(s: s) { step = .ready }
            case .ready: ReadyView(s: s) { step = .settings }
            case .settings: SettingsView(s: s, tab: tab, editingFolders: editingFolders)
            }
        }
        .onChange(of: step) { DispatchQueue.main.async { NSApp.windows.first { $0.isVisible }?.center() } }
    }
}

struct Feature: View {
    let symbol: String, title: String, text: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(.tint).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct WelcomeView: View {
    @ObservedObject var s: Settings
    let next: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).padding(.top, 28)
            Text("Welcome to Unload").font(.system(size: 26, weight: .bold)).padding(.top, 12)
            Text("Connect a camera card and your media copies itself to your drive.")
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 6)
            VStack(alignment: .leading, spacing: 20) {
                Feature(symbol: "bolt.fill", title: "Automatic",
                        text: "Starts on its own when you connect a card. There’s nothing to open.")
                Feature(symbol: "checkmark.shield.fill", title: "Every file checked",
                        text: "Each copy is read back and compared with the card, so you know it’s safe to format.")
                Feature(symbol: "folder.fill", title: "Organized for you",
                        text: "Video, photos and audio go into a project folder named with the shoot date.")
            }
            .padding(.vertical, 30)
            if let problem = s.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).padding(.bottom, 16)
            }
            Button {
                s.chooseDestination()
                if !s.destination.isEmpty {
                    if !s.agentOn { s.autoStart.wrappedValue = true }
                    next()
                }
            } label: {
                Text("Choose Projects Folder…").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
            .disabled(s.problem != nil)
            Text("Pick the folder where your projects should go. It can be on an external drive, and you can change it later.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 10)
        }
        .padding(.horizontal, 48).padding(.bottom, 28)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct ReadyView: View {
    @ObservedObject var s: Settings
    let openSettings: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            ResultIcon(ok: true, size: 76).padding(.top, 32)
            Text("You’re All Set").font(.system(size: 26, weight: .bold)).padding(.top, 14)
            Text("Connect a camera card to try it. Your media will go to “\(s.place.title)”.")
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.top, 6)
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hand.raised.fill").font(.system(size: 20)).foregroundStyle(.tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("One more thing").font(.headline)
                    Text("The first time you connect a card, macOS asks if Unload can access it. Click Allow.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.top, 26)
            if let e = s.agentError {
                Label("Automatic import couldn’t be turned on. \(e)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).padding(.top, 12)
            }
            HStack {
                Button("Settings…", action: openSettings).controlSize(.large)
                Spacer()
                Button("Done") { NSApp.terminate(nil) }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 28)
        }
        .padding(.horizontal, 40).padding(.bottom, 24)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}

func runSettings(step: RootView.Step? = nil, tab: SettingsView.Tab = .general, editingFolders: Bool = false) {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    makeMenu(withAppMenu: true)
    if step == nil { requireInstalledCopy(); Agent.repairIfMoved() }
    let s = Settings()
    let host = NSHostingController(rootView: RootView(s: s, step: step ?? (s.destination.isEmpty ? .welcome : .settings), tab: tab, editingFolders: editingFolders))
    host.sizingOptions = [.preferredContentSize]
    let window = NSWindow(contentViewController: host)
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.title = "Unload"
    let closer = Closer()
    window.delegate = closer
    window.layoutIfNeeded()
    window.center()
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    withExtendedLifetime(closer) { app.run() }
}

/// A downloaded app opened straight from Downloads or the disk image runs from a hidden temporary copy
/// (App Translocation), and the background agent would point at a path that soon disappears.
/// Ask for it to be moved to Applications first.
func requireInstalledCopy() {
    let path = Bundle.main.bundlePath
    guard path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") else { return }
    let alert = NSAlert()
    alert.messageText = "Move Unload to Applications"
    alert.informativeText = "Drag Unload into your Applications folder, then open it from there. "
        + "It needs to stay in one place so it can start whenever a card is connected."
    alert.addButton(withTitle: "Show Applications Folder")
    alert.addButton(withTitle: "Quit")
    if alert.runModal() == .alertFirstButtonReturn {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
    }
    exit(0)
}
