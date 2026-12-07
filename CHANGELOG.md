# Changelog

## 1.0.0

The first release of SnipToolsMac.

- Snip a rectangle, a window, the full screen or a freeform shape with **⇧⌘2**.
- The snip is copied to the clipboard as soon as you let go, and a pop-up lets you open it in the
  editor or drag it into another app.
- Snips can also be saved to macOS's clipboard history (off by default, in Settings).
- Editor with pen, highlighter, eraser, shapes, text, crop, quick redact, undo/redo and zoom.
- Text extractor and color picker.
- Screen recording with microphone and system audio, saved as MP4, with GIF export.
- Lives in the menu bar and opens at login. Settings lets you change the shortcut, and explains
  when macOS or another app already uses the one you picked.
- Built and installed on your own Mac with `./install.sh`, removed completely with `./uninstall.sh`.
- Or with Homebrew: `brew install novalb12/tap/sniptoolsmac`, which also builds it on your Mac.
