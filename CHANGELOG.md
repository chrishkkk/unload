# Changelog

## 1.2.2 (2026-12-22)

- **Faster imports, with every check still in place.** Unload now reads the next part of a clip while it writes the last one, copies a few photos at a time, and writes to your backup drive at the same time as your main drive. In tests, video took about 25% less time, or almost 40% less with a backup on, and photos took about half the time.
- **Clearer speeds.** The window now shows how fast it's copying, then how fast it's checking, instead of one average of both.
- **Tells you when a drive is slow.** If your drive can't keep up, Unload says which one and how fast it's writing.

## 1.2.1 (2026-12-21)

- **"Safe to format" now covers every clip on the card.** Clips that were on your drive already used to be skipped by name and size alone. Now they're compared with the card too, and copied again if they're different.
- **Try Again.** If something goes wrong and the card is still in, pick up where it left off with one click, in the same project.
- **Show in Finder keeps the window open,** so you can still eject.
- **Fixed:** after pressing Stop, the next card in the same window stopped right away.
- **Fixed:** deleting a tagged folder, like Photos, in Edit Folders made its tag jump to the project folder. Settings now just says where those files will go.
- **Easier to read:** stronger colors in light mode, larger shortcut hints and larger eject buttons.

## 1.2 (2026-12-20)

- **A clearer import window.** Bigger thumbnails, projects listed by name with the date underneath, and the time left up front while it copies.
- **You know right away if a card is safe.** The result now says "A001 is safe to format" or "Don't format A001 yet" in large type, with new icons.
- **Return ejects the card** when an import is done. Esc closes the window.
- **Settings in tabs:** General, Projects, Cameras, Editing Apps and Advanced.

## 1.1 (2026-12-20)

- **Faster with a big archive.** Unload remembers what's in each project folder and only looks again in folders that changed, so it's ready to ask about a card sooner, especially on spinning drives and network storage. Every clip is still checked on the drive before it's skipped.

## 1.0 (2026-12-20)

First release.

- **Starts on its own.** Plug in a camera card and Unload pops up. Nothing to open.
- **Video, photos and audio.** Sony (XAVC, X-OCN, XDCAM), Canon Cinema EOS, mirrorless, drones and action cams, Blackmagic RAW and RED, plus RAW, JPEG and HEIF photos. External and audio recorders optional, and you can add your own cameras.
- **Every file checked.** Each copy is flushed to the drive, read back and compared with the card (SHA-256) before it counts. Nothing on the card is ever changed.
- **Never copies twice.** Anything already imported is skipped, and clips that reuse a name are saved as `NAME_2`.
- **Organized for you.** Each import goes into a project folder named with the shoot date, with Video, Audio and Photos folders inside, and an optional folder per shoot day. Drag the folders into any order and tag each one Video, Audio or Photos.
- **One key for the next card.** The project you're shooting is picked already. Type to search, use ↑ ↓, or press ⌘1–⌘5.
- **Thumbnails, copy speed and time left** in the pop-up.
- **One window for a whole shoot,** with Eject All at the end.
- **Back up to a second drive** at the same time, with both copies checked.
- **Copy metadata and proxies** (Sony XML, DJI GPS logs, photo XMP files, low-res proxies).
- **DaVinci Resolve and Lightroom.** Clips go into a Resolve project in matching bins with proxies linked; photos open in Lightroom ready to add.
- **Check for Updates,** with a notification when a new version is out.
- **Download and go.** One self-contained app for Apple silicon and Intel Macs, macOS 14 or later.
