import AppKit

// Unload.app
//   (no arguments)        opens the Settings window
//   --watch               imports any connected card (Importer.swift); the background agent starts this
//                         whenever a drive is connected
//   --ui                  shows the import window; the importer drives it in JSON lines
//   --notify title body   posts a notification
//   --install-agent       start automatically whenever a drive is connected
//   --remove-agent        stop doing that
//   --demo screen         shows a screen with sample data (welcome, ready, settings, projects, folders, cameras, apps, advanced,
//                         ask, progress, slow, done, failed)

signal(SIGPIPE, SIG_IGN)
let args = CommandLine.arguments
func arg(_ i: Int) -> String { args.count > i ? args[i] : "" }
switch arg(1) {
case "--watch": runImporter()
case "--ui": runUI(demo: nil)
case "--demo":
    switch arg(2) {
    case "welcome": runSettings(step: .welcome)
    case "ready": runSettings(step: .ready)
    case "settings": runSettings(step: .settings)
    case "folders": runSettings(step: .settings, tab: .projects, editingFolders: true)
    case "projects", "cameras", "apps", "advanced": runSettings(step: .settings, tab: SettingsView.Tab(rawValue: arg(2))!)
    default: runUI(demo: arg(2))
    }
case "--notify": notify(arg(2), arg(3))
case "--install-agent":
    do { try Agent.install(); print("Unload will start whenever a drive is connected.") }
    catch { print("Couldn’t set up the background agent:", error.localizedDescription); exit(1) }
case "--remove-agent": Agent.remove(); print("Unload won’t start on its own any more.")
default: runSettings()
}
