<div align="center">

<img src="ThoughtQueue/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" alt="ThoughtQueue logo" width="96">

# ThoughtQueue

**Capture quick notes from anywhere on your Mac, then copy them or send them straight to the app you use next.**

[![Release](https://img.shields.io/github/v/release/faulker/ThoughtQueue?style=flat-square)](https://github.com/faulker/ThoughtQueue/releases)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey?style=flat-square)
![Built with](https://img.shields.io/badge/built%20with-Swift-orange?style=flat-square)

<img src="docs/images/hero.png" alt="ThoughtQueue menu bar popover" width="380">

</div>

## What it does

ThoughtQueue lives in your menu bar. Select text in any app, press a hotkey, and it is saved as a plain markdown note. Later, copy it, or send it to an editor, a CLI tool, or an app like Claude Desktop with one click.

## Why use it

- ⚡ **No broken flow.** One hotkey captures your selection without switching windows.
- 🪶 **Plain files.** Notes are `.md` files in a folder you pick. No database.
- 🧩 **Run notes anywhere.** Set up your own "Open With" commands and app targets.
- 🔄 **Sync your way.** Use iCloud or Dropbox folders, or any S3-compatible bucket.
- 📱 **Android companion.** Same notes format, same bucket.

## Install

Download the latest `.dmg` from the [releases page](https://github.com/faulker/ThoughtQueue/releases), drag the app to Applications, and open it.

<details>
<summary>Build from source</summary>

Needs macOS 14+, Xcode 16+, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/faulker/ThoughtQueue.git
cd ThoughtQueue
./build.sh
open build/Build/Products/Debug/ThoughtQueue.app
```

</details>

## Quick start

1. Open ThoughtQueue and grant Accessibility permission when macOS asks (System Settings > Privacy & Security > Accessibility).
2. Select text in any app and press `Cmd+Shift+B` to save it.
3. Click the menu bar icon to copy, open, or send a note somewhere.

More: [User guide and screenshots](docs/GUIDE.md) · [Themes](docs/themes.md) · [Sync](docs/sync.md)

## Development

```bash
./build.sh
xcodebuild -project ThoughtQueue.xcodeproj -scheme ThoughtQueueTests test
```

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for releases, signing, and internals.

---

<div align="center">
<sub>Made by <a href="https://github.com/faulker">Winter Faulk</a> · <a href="https://github.com/faulker?tab=repositories">More projects</a></sub>
</div>
