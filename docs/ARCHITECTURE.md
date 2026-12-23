# How Unload works

## Processes

```
card connected
  └─ launchd (LaunchAgent com.chrishkkk.unload.agent: StartOnMount, RunAtLoad)
       └─ Unload --watch              the importer (src/app/Importer.swift)
            ├─ Unload --ui            the import window, one per card
            └─ Unload --notify        a notification ("No New Clips")
```

- **One self-contained app:** no Python or other runtime. macOS grants "Removable Volumes" access to Unload itself.
- **One window per session:** while cards keep coming, the importer reuses the same `--ui` window. When the next card's `ask` arrives, the window keeps the last result as a line at the top (with its own Eject), and the last result offers Eject All.
- **Why the window is its own process:** if the window can't be shown or crashes, the import carries on, and the result is shown in a new window.
- **One importer at a time:** the importer takes a lock (`~/Library/Application Support/Unload/.lock`). A second launch exits at once; the running one notices the new card within 5 seconds.
- **It stays running** while a card is connected or a window is open, then exits. Nothing runs in the background between imports.
- **Opening the app** (no arguments) shows the welcome screen or Settings.

## Files

| Path | What it is |
|---|---|
| `src/app/main.swift` | Reads the command-line arguments and picks a mode. |
| `src/app/Importer.swift` | `--watch`: finds cards and clips, skips ones already copied, asks, copies, logs. |
| `src/app/Copier.swift` | Copies one clip safely and checks it (see below). |
| `src/app/Lightroom.swift` | Opens the new photos in Lightroom Classic or Lightroom, ready to add. |
| `src/app/Resolve.swift` | Adds clips to a DaVinci Resolve project by running a Lua script with Resolve's own `fuscript`. |
| `src/app/Config.swift` | The camera presets, date styles and defaults, and reading `config.json` safely. |
| `src/app/Background.swift` | `--notify`. |
| `src/app/ImportWindow.swift` | `--ui`: the ask / progress / finished window, including Eject. |
| `src/app/Onboarding.swift` | The app window: welcome, "You're All Set", then Settings. |
| `src/app/Settings.swift` | The settings model; reads and writes `config.json`. |
| `src/app/SettingsView.swift` | The Settings screen: its five tabs and the Edit Folders sheet. |
| `src/app/Agent.swift` | Turns automatic import on and off (writes the LaunchAgent, runs `launchctl`). |
| `src/app/Updates.swift` | Checks GitHub for a newer release: the Settings banner, Check for Updates, and the once-a-day notification. |
| `src/app/Shared.swift` | Paths and small helpers. |
| `src/Info.plist` | App name, version, bundle ID, privacy text. |
| `tools/make_icon.swift` | Draws the app icon during the build. |
| `scripts/build.sh` | Builds `build/Unload.app` (Apple silicon and Intel, ad-hoc signed). |
| `scripts/package.sh` | Packs the app into `build/Unload-<version>.dmg`. |
| `.github/workflows/` | `ci.yml` tests every push; `release.yml` publishes the `.dmg` when a `v*` tag is pushed. |
| `tests/` | End-to-end tests that run the built app's importer against fake cards in a temporary folder. |

## Settings

`~/Library/Application Support/Unload/config.json` holds the settings. The Settings window writes it; the importer reads it at the start of every run. The camera list and defaults are defined once, in `Config.swift`, and used by both. `update.json` next to it remembers the last update check (`Updates.swift`: GitHub's latest release, at most once a day from the importer). Every value is checked when it is read (`Config.clean`), and a bad value falls back to its default.

## Import window protocol

The importer and the `--ui` window talk in JSON, one object per line.

Importer → window (stdin):

| `type` | Fields |
|---|---|
| `ask` | `card`, `summary`, `about` (formats and shoot date, shown on hover), `seconds` (0 = wait), `projects`, `prefix`, `untitled`, `recent` ([{`name`, `when`}]), `current` ({`name`, `cards`, `when`}, the shoot in progress), `thumbs` ([{`path`, `name`}], up to six files to preview) |
| `progress` | `title`, `detail`, `fraction` (0–1), `status`, `note` (which drive is writing slowly, when one is) |
| `finish` | `ok`, `title`, `detail`, `folder`, `eject` (card path or null), `card`, `short` (the result in a few words), `failed` ([{`name`, `reason`}]), `next` (what to do about a problem, or null) |

The window shows a project folder like `2026-12-18_Lakeside-Wedding` as "Lakeside Wedding" with its date (`spoken` in `Shared.swift`); the messages always carry the real folder name. It makes the thumbnails itself from `thumbs` (first frame and length, with AVFoundation). The importer remembers the last project picked in `last_import.json` in the settings folder, and offers it as `current` for `shoot_hours`.

Window → importer (stdout): `{"action": "new" | "existing" | "skip" | "timeout" | "stop" | "retry", "value": "..."}`. `retry` is Try Again: its value is the card's path, and the card is imported again into the same project without asking.

## How a clip is copied

1. Skip it if a file with the same name and size is already anywhere in the destination (also as `NAME_2`). When the copying is done, each skipped clip is read from the card and compared (SHA-256) with the copy that was there. One that turns out to be different is copied after all, and the card is only called safe to format when every clip matches. A card with nothing new isn't compared; it gets a "No New Clips" notification that doesn't say it's safe.
2. Copy it to a hidden `.NAME.importing` file next to where it will end up, hashing (SHA-256) as it reads. The system cache is bypassed (`F_NOCACHE`).
3. Flush it to the drive (`F_FULLFSYNC`), then read the copy back and compare the size and checksum.
4. Only then give it its real name, with an atomic rename that never replaces a file (`RENAME_EXCL`; on drives that can't do that, such as exFAT, it checks first). If a *different* file already has the name, use `NAME_2`, `NAME_3`…
5. Any leftover `.importing` file is deleted on the next run.

To save time, `stream` in `Copier.swift` reads the next 8 MB while the last 8 MB are being hashed and written, and waits for all of that before going on. Files up to 100 MB are copied four at a time, bigger ones one by one. Every file still goes through the steps above in order. Two files that want the same name at the same time take turns (`Claims`).

With a backup drive, the card is read once and written to both drives at the same time; each copy is flushed and read back on its own, also at the same time. A clip is copied only to the drives that don't have it yet, so a backup drive that was unplugged catches up next time.

With **Copy metadata and proxies** on, files next to a clip with the same name (or the name plus a code, like Sony's `C0001M01.XML`) and the camera's proxy folder (Sony `SUB`) are copied the same way. Proxies are saved in a `Proxy` folder with the clip's name, which is where Resolve and Premiere look for them.

The card is only ever opened for reading.

## DaVinci Resolve

When **Add clips to DaVinci Resolve** is on, the importer writes a small Lua script and runs it with `fuscript`, the script runner inside DaVinci Resolve.app, so nothing else needs installing. It starts Resolve if needed, opens or creates the project named after the project folder, makes bins matching the folders, imports only clips the project doesn't have yet, and links each clip's proxy. Resolve must allow external scripting (Preferences → System → General).
