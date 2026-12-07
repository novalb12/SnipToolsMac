# SnipToolsMac

[![Tests](https://github.com/novalb12/SnipToolsMac/actions/workflows/tests.yml/badge.svg)](https://github.com/novalb12/SnipToolsMac/actions/workflows/tests.yml)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-blue)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

A snipping tool for the Mac, inspired by the one on Windows. Press **⇧⌘2**, drag over anything on
screen, and it's on your clipboard, ready to paste or mark up.

> 🤖 **Built with AI.** SnipToolsMac was written with the help of an AI coding assistant (Claude by
> Anthropic). I directed the work, tried every build on my own Mac and decided what stayed in. The
> code is all here for you to read, and it comes with tests that cover every function.

## Why I made this

I like the Snipping Tool on Windows. One shortcut, drag, and the snip is on the clipboard. A small
pop-up lets me mark it up if I want to, and stays out of the way if I don't. It's simple and
seamless: there are no extra steps between seeing something and pasting it where I need it.

On the Mac I couldn't find anything that felt the same. The built-in screenshot tool saves files to
the desktop by default, and the third-party apps I tried were either paid, packed with features I didn't
need, or just didn't work the way I was used to. So I built the one I wanted, just as simple,
and made it free.

## Highlights

- **One shortcut, ⇧⌘2.** Snip a rectangle, a window, the full screen or a freeform shape. The screen
  freezes while you drag, and the snip is copied the moment you let go.
- **A pop-up after each snip.** Click it to open the editor, or drag it straight into another app.
- **A quick editor.** Pen, highlighter, shapes, text, crop and eraser, plus a one-click redact for
  emails and phone numbers. **⌘C** copies and closes, so you're back where you were, ready to paste.
- **Text extractor.** Drag over any text on screen, even in an image, and the text is on your clipboard.
- **Color picker.** A magnifier follows the pointer. Click to copy the color as HEX, RGB or HSL.
- **Screen recording.** Record an area, a window or a screen, with microphone and system audio.
  Save it as MP4 or export a GIF.
- **Private and free.** No account, no network connections, no ads.

## Safe to run

SnipToolsMac isn't a download from a stranger. You build it yourself from the code in this repo, so
what you run is exactly what you can read here.

- **No telemetry, no network.** The app never connects to the internet: no analytics, no crash
  reports, no update checks. Text recognition uses Apple's Vision framework, which runs on your Mac.
- **Only the permissions it needs:**
  - **Screen & System Audio Recording**, to see the screen for snips and recordings.
  - **Microphone**, only if you turn it on for a recording.
  - Nothing else: no Accessibility, no Full Disk Access, no contacts or location.
- **Your snips stay with you.** Snips go to the clipboard and nowhere else. Recordings are saved in
  `~/Movies/SnipToolsMac`.
- **Easy to remove.** `./uninstall.sh` deletes the app and everything it keeps.

Don't take my word for it: the code is all in [`src/`](src). Anything that leaves the app, like
opening System Settings or the login item, goes through one file,
[`src/App/Outside.swift`](src/App/Outside.swift).

## Screenshots

| Drag to snip | Mark it up |
|---|---|
| ![The snipping overlay](docs/screenshots/overlay.png) | ![The editor](docs/screenshots/editor.png) |
| **The pop-up after a snip** | **Settings** |
| ![The pop-up](docs/screenshots/popup.png) | ![Settings](docs/screenshots/settings.png) |

## Install

SnipToolsMac is built on your own Mac from this code. You don't need an Apple Developer account or
a certificate, and you don't have to trust an app signed by someone else.

**You need:** macOS 15 or later, and Apple's Command Line Tools (or Xcode).

**With Homebrew**, one line builds it, installs it and opens it:

```sh
brew install novalb12/tap/sniptoolsmac && sniptoolsmac
```

`sniptoolsmac` opens SnipToolsMac, and the first time it adds itself to Applications. To update, run
`brew upgrade sniptoolsmac`, then quit SnipToolsMac from its menu bar icon and run `sniptoolsmac`.
If you installed it with `./install.sh` before, run `./uninstall.sh` in that folder first.

**Without Homebrew:**

1. Open **Terminal** and install the Command Line Tools, if you don't have them yet:

   ```sh
   xcode-select --install
   ```

2. Download SnipToolsMac and install it:

   ```sh
   git clone https://github.com/novalb12/SnipToolsMac.git
   cd SnipToolsMac
   ./install.sh
   ```

   This builds the app, puts it in your Applications folder and opens it. Its icon appears in the
   menu bar.

3. **Allow screen recording.** macOS asks whether SnipToolsMac may record the screen. Click
   **Open System Settings**, switch **SnipToolsMac** on, and let macOS reopen it.
   - If SnipToolsMac isn't in the list, click **+** under the list and choose it from Applications.
   - If you clicked **Deny**, SnipToolsMac shows a window with an **Open System Settings** button.

4. Press **⇧⌘2** and drag. That's it.

**To update**, run this in the SnipToolsMac folder:

```sh
git pull && ./install.sh
```

Because each build is signed on your own Mac, macOS asks for the screen-recording permission again
after every update. Just allow it again.

## Uninstall

If you installed it with Homebrew, run `sniptoolsmac-uninstall`. Otherwise, in the SnipToolsMac
folder, run:

```sh
./uninstall.sh
```

This quits SnipToolsMac, stops it from opening at login, and removes the app, its permissions,
settings, log and caches. Your recordings in `~/Movies/SnipToolsMac` are kept. After that you can
delete the SnipToolsMac folder too.

## Shortcuts

| Anywhere | |
|---|---|
| ⇧⌘2 | Start a snip (change it in Settings) |

| While snipping | |
|---|---|
| R / W / F / E | Rectangle / Window / Full screen / Freeform |
| T / C | Text extractor / Color picker |
| V | Switch between picture and video |
| Shift or Space while dragging | Square selection / move the selection |
| Esc or right-click | Cancel |

| In the editor | |
|---|---|
| ⌘C | Copy and close |
| Esc | Close |
| ⌘S / ⌘P | Save as PNG or JPEG / Print |
| ⌘Z / ⇧⌘Z | Undo / Redo |
| ⌘+ / ⌘- / ⌘0 | Zoom in / out / actual size |

You can pick another shortcut in Settings. macOS's own shortcuts, like ⇧⌘3 and ⇧⌘4, can't be used,
because macOS handles them before any app sees them.

## If you like it

- ⭐ **Star this repo**, so more Mac users who miss the Snipping Tool can find it.
- 🐞 **Found a bug or have an idea?** [Open an issue](https://github.com/novalb12/SnipToolsMac/issues).
- 🛠️ **Want to help?** Pull requests are welcome. Run `./test.sh` first (windows open on screen for
  a few minutes while it runs). GitHub runs the same tests on every pull request.

## For developers

<details>
<summary>Tests, project layout and links</summary>

```sh
./test.sh                     # every test, then a report of any function no test ran
./test.sh EditorCropTests     # one group
```

The tests need no permissions and change nothing on your Mac. They draw a synthetic screen instead of
capturing yours, and use a private clipboard and private settings. Everything that reaches outside
the app goes through `src/App/Outside.swift`, which the tests replace with stand-ins.

```
build.sh                 build the app (install.sh and Homebrew use it)
.github/workflows/       Tests (every push) and Release (run by hand)
install.sh / uninstall.sh / test.sh   install it / remove everything / run the tests
resources/               Info.plist and the app icon
src/App/                 app delegate, menu bar, settings storage, first run, Outside.swift
src/Capture/             the overlay, screen capture, geometry and image helpers
src/Editor/              the editor window, canvas, tools and document
src/Recording/           recorder, recording bar, player, GIF export
src/Settings/            the Settings window
src/Hotkeys/             the global shortcut and the list of macOS's own shortcuts
src/Output/              clipboard, pop-up, file names and temporary files
src/Text/                text recognition, quick redact, color values
tests/                   feature tests
```

Scripts and Shortcuts can open `sniptoolsmac://capture?kind=image&tool=window` (kinds: image, video;
tools: rectangle, window, fullscreen, freeform, text, color), `sniptoolsmac://record` and
`sniptoolsmac://settings`.

**To release:** raise the version in `resources/Info.plist`, add a `## <version>` section to
`CHANGELOG.md`, and push. Then on GitHub, open **Actions → Release → Run workflow**. Once that
commit's tests pass, it tags the version, publishes the release with those notes, and updates the
formula in [novalb12/homebrew-tap](https://github.com/novalb12/homebrew-tap).

</details>

## License

[MIT](LICENSE) © 2026 novalb12. You're free to use, change and share it, as long as the copyright
notice and license text stay with every copy.
