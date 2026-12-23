<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/logo-dark.png">
    <img src="docs/screenshots/logo-light.png" width="120" alt="Unload logo">
  </picture>
</p>

<h1 align="center">Unload</h1>

<p align="center"><b>Plug in your camera card. Your media copies itself, gets checked, and lands in the right project folder.</b></p>

<p align="center">
  <img src="docs/screenshots/hero.png" width="820" alt="Unload asking which project a card is for, and the finished screen with Eject All">
</p>

<p align="center">
  <a href="https://github.com/chrishkkk/unload/releases/latest"><b>Download</b></a> ·
  <a href="#install">Install</a> ·
  <a href="#step-by-step-guide">How to use it</a> ·
  <a href="#settings">Settings</a> ·
  <a href="#keyboard-shortcuts">Shortcuts</a> ·
  <a href="#supported-cameras">Cameras</a> ·
  <a href="#troubleshooting">Help</a>
</p>

---

## Why I made this

Every shoot ended the same way: plug in the card, dig through folders, drag everything over, make a project folder and its subfolders, then wonder if it's actually safe to format the card.

So I built Unload. Now I plug in the card, press Return and walk away. When it's done, it tells me everything was copied and checked, and gives me an Eject button.

I make videos about filmmaking and the tools I use on my YouTube channel: **[@christianjduque](https://www.youtube.com/@christianjduque)**

## What it does

| | |
|---|---|
| **Starts on its own** | Plug in a card and Unload pops up. Nothing to open. |
| **Finds everything** | Video, photos (RAW and JPEG) and audio, wherever your camera keeps them. |
| **Never copies twice** | Anything you've already imported is skipped, even if you've moved it. |
| **Files it for you** | Each import goes into a project folder like `2026-12-18_Lakeside-Wedding`, with your subfolders inside. |
| **Checks every file** | Each copy is read back from your drive and compared with the card before it counts. |
| **Backs up as it goes** | Optionally copies to a second drive at the same time. |
| **Hands off to your editor** | Optionally puts the clips in a DaVinci Resolve project and opens the photos in Lightroom. |
| **Tells you when it's safe** | Eject the card right from the window, then format it in your camera. |

It never deletes or changes anything on your card.

### How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/how-it-works-dark.svg">
    <img src="docs/diagrams/how-it-works-light.svg" width="820" alt="Plug in a card, pick a project, copy and check every file, then eject. Backup, DaVinci Resolve and Lightroom are optional extras.">
  </picture>
</p>

The dotted steps are optional. Turn them on in [Settings](#settings).

---

## Install

You need a Mac on **macOS 14 (Sonoma) or later**. Apple silicon and Intel both work.

1. Download **Unload-x.x.dmg** from the [latest release](https://github.com/chrishkkk/unload/releases/latest).
2. Open it and drag **Unload** into **Applications**.
3. Open **Unload** from Applications.

The first time you open it, macOS stops it with this message. That's normal for apps downloaded outside the App Store, and you only have to allow it once:

<p align="center"><img src="docs/screenshots/install-not-opened.png" width="300" alt="Unload.app Not Opened: Apple could not verify Unload.app is free of malware"></p>

1. Click **Done**.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Next to *"Unload.app" was blocked to protect your Mac*, click **Open Anyway**.

<p align="center"><img src="docs/screenshots/install-open-anyway.png" width="540" alt="Privacy & Security: Unload.app was blocked to protect your Mac, with an Open Anyway button"></p>

4. Enter your Mac password, then click **Open Anyway** again. Unload opens, and from now on it opens normally.

---

## Step-by-step guide

### 1. Set it up (once)

<p align="center"><img src="docs/screenshots/setup.png" width="760" alt="The welcome screen and the You're All Set screen"></p>

- Click **Choose Projects Folder…** and pick where your projects should go. It can be on an external drive.
- That's it. Automatic import is on.
- The first time you plug in a card, macOS asks if Unload can access removable volumes. Click **Allow**.

### 2. Plug in a card and pick a project

<p align="center"><img src="docs/screenshots/pick-project.png" width="470" alt="The pop-up with clip thumbnails and the current shoot selected"></p>

A window pops up with the first frames of what's on the card, so you know which card it is. Projects are listed by name, with the shoot date underneath: `2026-12-18_Lakeside-Wedding` shows as **Lakeside Wedding**, Dec 18. Hover over one to see its full folder name.

- **First card of a shoot:** type a name like `lakeside wedding` and press **Return**. It becomes `2026-12-18_Lakeside-Wedding`.
- **Next card of the same shoot:** the project is already picked (marked *This shoot*). Just press **Return**.
- **Going into an older project:** type to search, use **↑ ↓**, or press **⌘2–⌘5**.
- **Away from your desk?** After a minute it imports into a new *Untitled* project, so nothing is missed.

### 3. Let it copy

<p align="center"><img src="docs/screenshots/importing.png" width="470" alt="Importing with copy speed and time left"></p>

You'll see the time left and how fast it's copying, then checking. If your drive is slowing things down, Unload tells you. Press **Stop** any time; nothing half-copied is left behind.

### 4. Eject

<p align="center"><img src="docs/screenshots/done.png" width="470" alt="A001 is safe to format, with Show in Finder, Done and Eject"></p>

*Safe to format* means every file on the card is on your drive **and checked**. If some clips were there already, Unload compares those with the card too before it says so. Press **Return** to eject, then format the card in your camera like normal.

### 5. Several cards? Same window

<p align="center"><img src="docs/screenshots/several-cards.png" width="470" alt="Finished cards listed at the top with Eject All"></p>

Plug in the next card whenever you like. It shows up in the same window, finished cards stay listed at the top with their own eject button, and the last one has **Eject All**.

> **If something goes wrong** (say a card gets bumped out), Unload lists exactly which files didn't make it and tells you **not to format the card yet**. Plug it back in and it copies only what's missing. If the card is still in, just click **Try Again**.

---

## What ends up on your drive

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/folders-dark.svg">
    <img src="docs/diagrams/folders-light.svg" width="720" alt="A project folder with Video, Audio and Photos inside, proxies in Video/Proxy, and an import log">
  </picture>
</p>

You choose the folder names in **Settings → Projects → Edit Folders…**. Turn on **Separate folder for each shoot day** and each day gets its own dated folder inside `Video`, `Audio` and `Photos`.

### How your media stays safe

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/diagrams/safe-copy-dark.svg">
    <img src="docs/diagrams/safe-copy-light.svg" width="820" alt="Each file is read from the card, written to a temporary file, flushed to the drive and read back. If it matches exactly it gets its real name; if not, you're told and the card stays safe.">
  </picture>
</p>

The comparison uses a SHA-256 checksum, the same kind of check professional data wranglers use. If two different clips have the same name (action cams do this a lot), the second one is saved as `NAME_2`. Nothing is ever overwritten.

---

## Settings

Open **Unload** from Applications any time.

<p align="center"><img src="docs/screenshots/settings.png" width="460" alt="Unload settings"></p>

Settings has five tabs. Switch between them with **⌘1–⌘5**.

**General**

| Setting | What it does |
|---|---|
| **Automatic Import** | The main on/off switch. |
| **Projects go to** | The folder your project folders go in, and how much space is free. If that drive isn't plugged in, Unload waits and tells you. |
| **Back up to a second drive** | Copies every file to a second drive at the same time, and checks both copies. If the backup drive isn't plugged in, it tells you not to format the card yet, and catches up next time. |
| **Suggest the last project for** | How long the project you just used stays at the top for the next card (4 hours by default). |
| **If you don't answer** | How long to wait before importing on its own, or keep waiting. |

**Projects**

| Setting | What it does |
|---|---|
| **Folder name** | How project folders are named: `YYYY-MM-DD_My-Project`, `DD-MM-YYYY_My-Project`, `MM-DD-YYYY_My-Project`, `YYYYMMDD_My-Project`, or just `My-Project`. *My-Project* is the name you type when a card goes in. The example below it updates as you change it. |
| **Edit Folders…** | The folders inside each new project. Drag them into any order, and tag each one **Video**, **Audio**, **Photos** or no tag to choose what goes in it. Numbered names like `01_Video` renumber themselves when you reorder. |
| **Separate folder for each shoot day** | Puts each day's files in a dated folder. Handy for multi-day shoots. |

**Cameras**

| Setting | What it does |
|---|---|
| **Camera list** | Which cameras to look for. See [Supported cameras](#supported-cameras). |
| **Copy metadata and proxies** | On by default. Also copies the files cameras write next to each clip: Sony XML, DJI GPS logs, photo XMP files, and low-res proxies. |

**Editing Apps**

| Setting | What it does |
|---|---|
| **Add clips to DaVinci Resolve** | Off by default. After an import, opens a Resolve project with the same name, with clips in bins that match your folders and proxies linked. |
| **Open photos in Lightroom** | Off by default. After an import, Lightroom opens with the new photos, ready to add with one click. |

**Advanced**

| Setting | What it does |
|---|---|
| **Keep free** | Space to always leave on your drive (5 GB by default). |
| **Import logs** | Where the spreadsheet of every clip copied goes. It's saved in the project folder unless you choose another place. |
| **Activity log** | What Unload did and when. |
| **Check for Updates** | Looks for a new version right away. |

<details>
<summary><b>More settings screens</b></summary>
<br>
<p align="center">
  <img src="docs/screenshots/settings-projects.png" width="400" alt="The Projects tab">
  <img src="docs/screenshots/folders.png" width="400" alt="Edit Folders">
</p>
<p align="center"><img src="docs/screenshots/cameras.png" width="400" alt="The Cameras tab">
</p>
</details>

<details>
<summary><b>Setting up DaVinci Resolve</b></summary>
<br>

In Resolve, open **Preferences → System → General** and set **External scripting using** to **Local**. Unload opens Resolve if it's closed, then creates (or opens) a project named after your project folder.

| On your drive | In Resolve |
|---|---|
| `Video/` | `Video` bin |
| `Video/2026-12-18/` | `Video › 2026-12-18` bin |
| `Video/Proxy/C0001.MP4` | Linked as the proxy for `C0001.MP4` |
| `Photos/` | Not added (photos go to Lightroom) |

Clips already in the project aren't added twice.
</details>

<details>
<summary><b>Setting up Lightroom</b></summary>
<br>

Works with **Lightroom Classic** and **Lightroom**. When an import finishes, Lightroom opens with only the new photos, ready to add. Lightroom doesn't let other apps add photos for you, so that last click is yours.
</details>

---

## Keyboard shortcuts

In the pop-up, you never need the mouse:

| Key | Does |
|:---:|---|
| **Return** | Import into the highlighted project |
| **↑ ↓** | Move through the list |
| *Type* | Search your projects, or name a new one |
| **⌘1–⌘5** | Jump straight to a project in the list |
| **Esc** | Skip this card |

When an import is done, **Return** ejects the card and **Esc** closes the window. After a problem, **Return** tries again if the card is still in.

---

## Supported cameras

| Setting | Picks up | Goes in |
|---|---|---|
| Sony | XAVC / XAVC S, X-OCN, XDCAM | Video |
| Canon Cinema EOS | XF-AVC | Video |
| Mirrorless, drones and action cams | Video from Canon, Nikon, Fujifilm, Panasonic, DJI, GoPro, Insta360 | Video |
| Blackmagic RAW | `.braw` | Video |
| RED | `.r3d` | Video |
| Photos | RAW (Sony, Canon, Nikon, Fujifilm, Panasonic, OM System, Leica, Hasselblad, DJI, GoPro, DNG), JPEG, HEIF | Photos |
| External recorders *(off by default)* | Atomos, Blackmagic ProRes `.mov` | Video |
| Audio recorders *(off by default)* | Zoom, Tascam, DJI Mic, Rode `.wav` | Audio |

Turn each one on or off in **Settings → Cameras**. Camera not listed? [Open an issue](https://github.com/chrishkkk/unload/issues) and let me know.

<details>
<summary><b>Add your own camera</b></summary>
<br>

Your settings live in `~/Library/Application Support/Unload/config.json`. Add an entry under `custom_cameras`:

```json
"custom_cameras": [
  {
    "name": "Ninja recorder",
    "rules": [
      {"folders": ["NINJA*"], "ext": [".mov"], "depth": 1, "label": "ProRes"}
    ]
  }
]
```

| Field | Meaning |
|---|---|
| `folders` | Where the files are on the card. `*` matches anything, case doesn't matter, `""` is the top of the card. |
| `ext` | File types to copy. |
| `depth` | How many folders deeper to look (default 0). |
| `to` | `"video"` (default), `"audio"` or `"photo"`. |
| `label` | What to call them in the pop-up (default: the file type). |
</details>

---

## Troubleshooting

| What you see | What to do |
|---|---|
| Nothing happens when I plug in a card | Open Unload and check **Automatic Import** is on and your camera is on in **Cameras**. Then check **System Settings → Privacy & Security → Files & Folders → Unload → Removable Volumes**. |
| *"…isn't connected"* | Your projects folder (or backup) is on a drive that isn't plugged in. Plug it in and the import starts. |
| *"Not Enough Space"* | Free up room on your drive, or pick a different projects folder. Unload always leaves 5 GB free (change it in **Settings → Advanced**). |
| *"Don't format … yet"* | Some files weren't copied, or the backup drive wasn't plugged in. The window says which. Connect the backup drive if that was it, then click **Try Again**, or plug the card back in if it came out. Unload copies only what's missing. |
| Clips didn't show up in Resolve | Set **Preferences → System → General → External scripting using** to **Local** in Resolve. |

<details>
<summary><b>What a problem looks like</b></summary>
<br>
<p align="center"><img src="docs/screenshots/problem.png" width="470" alt="Don't format A001 yet, with the list of files"></p>
<p align="center"><img src="docs/screenshots/try-again.png" width="470" alt="The same message with the card still in, and a Try Again button"></p>
</details>

The activity log is in **Settings → Advanced → Activity log**. If you're stuck, [open an issue](https://github.com/chrishkkk/unload/issues) with what it says.

---

## Updates

Unload checks GitHub for a new version at most once a day and sends you a notification when there is one. A banner also shows up at the top of Settings with a **Download** button. You can check any time with **Unload → Check for Updates…** or in **Settings → Advanced**.

To update, download the new `.dmg` and drag **Unload** into Applications, replacing the old one. Your settings stay.

---

## Uninstall

1. Open Unload and turn off **Automatic Import**.
2. Drag Unload from Applications to the Trash.

<details>
<summary><b>Build it yourself</b></summary>
<br>

You need Xcode or Apple's Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/chrishkkk/unload.git
cd unload
./install.sh
```

`make help` lists the other tasks, like `make test`. How it all fits together is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
</details>

## License

[MIT](LICENSE) © 2026 Christian Duque
