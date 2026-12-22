# Foxbrush

<img src="assets/logo.png" width="128" alt="Foxbrush logo">

Brush the edges of your MacBook trackpad to control things. A small menu bar app.

## Install

```bash
brew install cipherleaf/tap/foxbrush
```

Then start it:

```bash
foxbrush
```

Allow it under System Settings > Privacy & Security > Accessibility when asked.

## Gestures

| Do this | To get |
| --- | --- |
| Slide up or down the right edge | Volume |
| Slide up or down the left edge | Screen brightness |
| Slide left or right along the top edge | Keyboard light |
| Slide along the bottom edge | Skip back or forward (arrow keys) |
| Press the middle of the bottom edge | Play or pause |
| Double tap the top right corner | Mute |

Each edge can be turned off from the menu bar, where you can also set sensitivity and edge width.

## Start at login

```bash
brew services start foxbrush
```

## Notes

- Needs macOS 13 or later and the Xcode Command Line Tools (it builds on your Mac).
- It uses private Apple frameworks for touches and brightness, so a macOS update could break it.
- After an upgrade, macOS may ask for Accessibility access again. Remove the old entry and add it back.
- `"$(brew --prefix foxbrush)/Foxbrush.app/Contents/MacOS/foxbrush" --doctor` shows what works on your Mac.

## Uninstall

```bash
brew services stop foxbrush
brew uninstall foxbrush
```
## License

The code is MIT licensed. The logo and icons in `assets/` are not: all rights reserved.

