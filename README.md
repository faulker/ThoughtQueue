# ThoughtQueue

A macOS menu bar app for capturing quick notes from anywhere and doing something useful with them right away -- copy them, or run them straight into whatever app or command you use next. Notes are plain markdown files on disk, not locked in a database or tied to any one destination.

[Project page on sleepymagpie.com](https://sleepymagpie.com/tools/thoughtqueue.html)

## Why

You're reading something, debugging code, or thinking out loud and want to jot it down without breaking flow. ThoughtQueue lives in your menu bar: grab text with a hotkey (or just type a note), file it into a category, and when you're ready, copy it or fire it off to an editor, a CLI tool, or an app like Claude Desktop with one click.

## Features

- **Global hotkeys** -- capture selected text from any app without switching windows
- **Quick capture** -- one shortcut saves instantly, no interruption
- **Detailed capture** -- a second shortcut opens the note editor pre-filled with the selection so you can adjust it before saving
- **Add note** -- write a note from scratch via the `+ Add` button in the menu bar popover, or start a checkbox list with `+ List`
- **Note editor** -- a single window per note with a view/edit toggle: markdown renders by default, click or start typing to edit the raw text, with autosave and full undo/redo (Cmd+Z / Cmd+Shift+Z). Pressing Return at the end of a list item continues the list (`1. ` becomes `2. `, bullets and `- [ ]` tasks repeat), and Return on an empty item ends it. Fenced ```` ``` ```` code blocks and `inline code` render in a shaded monospaced style. Option-drag down several lines to get a cursor on each line: typing, deleting and selection keys (e.g. Shift+Option+Left) apply at every cursor, Escape returns to one
- **Checklists** -- a note whose lines are all `- [ ]` items opens as a real checkbox list rather than a markdown document: every box is always clickable, each item is its own field, and there is no edit mode to enter or leave. Start one with `+ List` in the popover. It is still a plain `.md` file using standard task syntax, so it renders as a checklist on GitHub too. Right-click any task list inside a regular note and choose "Move List to New List Note" to split it out
- **Navigation panel** -- the note window has a collapsible panel on the left listing every note grouped by category, with a search field. Hidden by default; the sidebar button in the header (or Ctrl+Cmd+S) reveals it, and picking a note switches the window over to it
- **Copy, don't just open** -- one click to copy a note's full body or its file path straight to the clipboard, right from its row
- **Clone note** -- duplicate a note from the popover row; the copy keeps the same body and category, titled `copy <original>`
- **Run notes anywhere** -- configurable "Open With" destinations: run a shell command against the note's file (open it in an editor, hand it to a CLI tool, whatever `{path}` template you want), or paste it into an app like Claude Desktop. No actions are set up by default; add, edit, or remove your own in Preferences
- **Categories** -- organize notes however you want; create, rename, move between, archive, or delete categories, with folders on disk to match. Archived folders stay on disk but their notes drop out of the menu bar list. New categories can also be created inline from any category dropdown. Give a category a color from the Category Manager (click its swatch or Color); it tints the category's name in the dropdown, side panel and menu bar list, and syncs to Android
- **Cmd+Q control** -- Cmd+Q asks before quitting by default, and Preferences can make it close the front window or do nothing
- **New notes from the side panel** -- the "+" button or right-click menu creates a note or list in the same window
- **Working document** -- (per Mac, never synced) optionally designate one note as the default sink so quick captures append to it instead of creating a new file each time. Double-click the menu bar icon to open it; if none is set, a picker asks you to choose one
- **Menu bar list sorting** -- sort by last edited or grouped by category from the button beside the search field; the default is set in Preferences > Notes
- **On-device auto-title & auto-category** -- optional, macOS 26+: suggests a title and category for each capture via Apple's on-device model, with a review toast to accept, tweak, or dismiss
- **Local, plain-text storage** -- notes are `.md` files in a folder you choose; no database, so they're greppable and easy to sync or back up yourself
- **Synced settings** -- on by default: your preferences (hotkeys, fonts, Open With actions, and the rest) are mirrored into the store folder, so if that folder is in iCloud/Dropbox they follow you to your other devices. Turn it off in Preferences to keep settings local
- **Themes** -- pick a light and a dark theme (built-ins: Organic Light, Porcelain, Organic Dark, Midnight), or load your own JSON theme files
- **Customizable hotkeys** -- change shortcuts in Preferences
- **Auto-update** -- for installed / downloaded copies, checks GitHub Releases at launch and on an interval you choose, then offers to download, verify, install, and restart itself. Local Xcode / `build.sh` builds skip this. Turn it off or check on demand in Preferences

## Android

There's an Android companion app in [`android/`](android/). It uses the same notes format and syncs through the same S3 bucket, and covers notes, categories, checklists, themes, and local, S3, or both storage. Desktop-only features (global hotkeys, Open With, auto-update, on-device auto-title) are not included. Build and release details are in [`android/README.md`](android/README.md).

## Screenshots

### Menu bar popover
Left-click the menu bar icon to see your notes with quick actions (copy, open with, clone, delete):

<img src="screenshots/popover.png" alt="Menu bar popover showing notes list" width="400">

### Note editor
Every note opens in its own window with a view/edit toggle; markdown renders by default:

<img src="screenshots/note-editor.png" alt="Note editor showing rendered markdown" width="500">

### Navigation panel
The collapsible sidebar lists every note grouped by category, with search:

<img src="screenshots/sidebar.png" alt="Note window with the navigation sidebar open" width="600">

### Preferences
Split into toolbar panes: General (login, Cmd+Q, updates), Appearance (themes, interface font), Notes (how notes open, editor font, "Open With" destinations), Capture (hotkeys, review toast, auto-intel), and Storage & Sync:

<img src="screenshots/preferences.png" alt="Preferences window" width="400">

## Requirements

- macOS 14.0+ (macOS 26+ for optional on-device auto-title/auto-category)
- Xcode 16.0+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (for building from source)
- Nothing else is required out of the box. "Open With" actions start empty; wire up any app or command you actually use, such as [Claude Desktop](https://claude.ai/download) or [Zed](https://zed.dev)

## Install

```bash
brew install xcodegen  # if you don't have it

git clone <repo-url>
cd ThoughtQueue
```

### Debug build (local development)

Unsigned, fastest, what you want while iterating:

```bash
./build.sh              # defaults to Debug; also builds the Android debug APK
# or: ./build.sh Debug
open build/Build/Products/Debug/ThoughtQueue.app
```

The script prints the APK path when it finishes (`android/app/build/outputs/apk/debug/app-debug.apk`).

### Production build (signed for distribution)

Signs with your **Developer ID Application** certificate and enables the hardened runtime, producing an app you can distribute outside the Mac App Store.

Prerequisites (one-time):

1. Apple Developer account.
2. Install your `Developer ID Application` certificate into your login keychain. Easiest path: Xcode → Settings → Accounts → your Apple ID → **Manage Certificates** → `+` → **Developer ID Application**.
3. Verify it shows up:

   ```bash
   security find-identity -v -p codesigning
   ```

   You should see at least one line containing `"Developer ID Application: Your Name (TEAMID)"`.

Then build:

```bash
./build.sh Release
open build/Build/Products/Release/ThoughtQueue.app
```

The same command builds the Android release APK and prints its path. Without the keystore env vars from the Android README, that APK is unsigned.

The script auto-detects the first `Developer ID Application` identity in your keychain, extracts your Team ID, signs the app with hardened runtime and a secure timestamp, then runs `codesign --verify` to confirm the signature is valid. If no identity is found, the build fails with a clear error.

The output binary is signed but **not notarized**. For personal use or distribution to users who can right-click → Open, signing is enough. For frictionless distribution, notarize it, which is what the [release workflow](#releasing) does for you.

### Or use Xcode directly

```bash
xcodegen generate
open ThoughtQueue.xcodeproj
# Build and run with Cmd+R
```

To keep ThoughtQueue available, drag `ThoughtQueue.app` to your Applications folder.

## Releasing

`.github/workflows/release.yml` builds a universal (arm64 + x86_64) app on a macOS runner, runs the test suite, signs and notarizes it when the Apple secrets are present, then publishes a GitHub Release with a `.dmg`, a `.zip`, and `checksums-sha256.txt`. A parallel job builds the Android APK and AAB for the same version and they're attached to that same release (details and Android signing secrets in [`android/README.md`](android/README.md#releasing)). A signed sideload of the Android app can install a later `ThoughtQueue-<version>.apk` from that release itself (not the `.aab`); see [`android/README.md`](android/README.md#updates).

Two ways to trigger it:

1. **Actions → Release → Run workflow**, pick `patch`, `minor`, or `major`. The workflow bumps `CFBundleShortVersionString` and `CFBundleVersion` in `ThoughtQueue/Info.plist`, commits that, tags it, and releases.
2. **Push a tag yourself**: `git tag v1.2.0 && git push origin v1.2.0`. The version comes from the tag and no commit is made.

### Repository secrets

All of these are optional. With none of them set you still get a release, just ad-hoc signed (users have to right-click > Open, and the release notes say so).

| Secret | Purpose |
| --- | --- |
| `MACOS_CERTIFICATE` | Developer ID Application certificate as a base64-encoded `.p12` |
| `MACOS_CERTIFICATE_PASSWORD` | Password used when exporting that `.p12` |
| `APPLE_TEAM_ID` | 10-character Apple Developer Team ID |
| `APPLE_NOTARY_KEY` | App Store Connect API key as a base64-encoded `.p8`, enables notarization |
| `APPLE_NOTARY_KEY_ID` | 10-character Key ID for that API key |
| `APPLE_NOTARY_ISSUER_ID` | Issuer ID (UUID) for that API key |
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | Signs the Android APK; without them it's released unsigned |
| `RELEASE_PAT` | Only needed if branch protection blocks the default token from pushing the version-bump commit |

Signing needs `MACOS_CERTIFICATE`, `MACOS_CERTIFICATE_PASSWORD`, and `APPLE_TEAM_ID`. Notarization additionally needs `APPLE_NOTARY_KEY`, `APPLE_NOTARY_KEY_ID`, and `APPLE_NOTARY_ISSUER_ID`.

To export the certificate: Keychain Access, right-click your `Developer ID Application` identity, **Export** as `.p12`, then

```bash
base64 -i Certificates.p12 | pbcopy
```

and paste that into the `MACOS_CERTIFICATE` secret.

To get the notary API key: [App Store Connect > Users and Access > Integrations > Keys](https://appstoreconnect.apple.com/access/integrations/api), create a key with the **Developer** role, download the `.p8` (Apple only lets you download it once), then

```bash
base64 -i AuthKey_XXXXXXXXXX.p8 | pbcopy
```

and paste that into the `APPLE_NOTARY_KEY` secret. The Key ID and Issuer ID are shown on the same page.

The manual run also has a **Skip the test suite** checkbox for the case where CI tests are broken but you need to ship. It applies to that one run only; tag pushes always run the tests.

## Setup

On first launch, ThoughtQueue appears in your menu bar with a `"` icon. macOS will prompt you to grant **Accessibility permission** (System Settings > Privacy & Security > Accessibility). This is required for global hotkeys and text capture to work.

## Usage

### Capture text

| Action | Default Shortcut | What happens |
|---|---|---|
| Quick capture | `Cmd+Shift+B` | Saves selected text instantly (to the working document if one is set, otherwise a new note) |
| Detailed capture | `Cmd+Shift+Option+B` | Opens the note editor pre-filled with the selection so you can adjust text and category before saving |

Select text in any app, hit the shortcut, and keep working. A toast confirms the capture. Use the `+ Add` button in the menu-bar popover to start a note from scratch instead.

### Manage your notes

- **Left-click** the menu bar icon to open a popover with a searchable notes list and quick actions on each row (Open with, Clone note, Copy note, Copy path, Delete)
- **Double-click** the menu bar icon to open your working document. Set one first by right-clicking a note in the note window's navigation panel and picking **Set as Working Document**
- **Right-click** the menu bar icon for Categories, **Open Notes Folder** (reveals the store folder in Finder), Preferences, or Quit

### Delete a note

Click the trash icon on a row and the row itself asks "Delete?" right there in the popover, with a checkmark to confirm and an x to back out. No dialog is thrown over the menu bar, and the prompt cancels itself if you move off the row or wait a few seconds.

### Copy a note

Click the **Copy note** icon on any row to copy its full body, or **Copy path** to copy its absolute file path -- no need to open the note first.

### Run a note anywhere

Click **Open With** (or the arrow icon on a row) to send a note to one of your configured destinations. Two kinds of destination:

- **Command** -- runs a shell command with the note's file path substituted in, e.g. `zed {path}` or `code {path}`. Point it at any editor or CLI tool.
- **App input** -- activates an app and either types `@<path>` (file-reference style, which suits Claude Desktop) or pastes the note's full body.

Configure destinations in **Preferences > Notes > Open With actions**: add, edit, or delete your own actions. None are created by default.

### Edit a note

Every note opens in a single view/edit window. It opens read-only with markdown rendered; click, double-click, or start typing (configurable in Preferences) to switch to raw-text edit mode. Edits autosave on save/close, and the usual Cmd+Z / Cmd+Shift+Z undo/redo works while editing.

### Checklists

Click `+ List` in the popover to start one. It opens as a checkbox list with the first item ready
to type: press Return for the next item, Return on an empty item to finish, and Backspace at the
start of an item to merge it back into the one above. Tab and the arrow keys move between items.

A list note is never a markdown document in the editor. There is no view/edit toggle on it, and
nothing you click or type switches it into raw text, so a checkbox is always just a checkbox:
click it and it ticks off and saves. Checked items stay where they are, struck through, so the
list never reshuffles under you. Headings become section labels, so you can group items under
`# Groceries` and `## Hardware`.

On disk it is still ordinary markdown using `- [ ]` / `- [x]` task syntax, so a list stays
greppable, syncs like any other file, and renders as a checklist on GitHub. Editing an item only
rewrites that line; everything else in the file is left byte for byte alone, including indentation,
`*` or `+` bullets, and Windows line endings.

Whether a note is a list is a property of the note, never a guess about its contents. `+ List`
makes a list; `+ Add` makes a markdown document. Typing `- [ ] milk` into an ordinary note does not
turn it into a list behind your back, and deleting the last checkbox out of a list does not stop it
being one. To change a note's kind, use **View > Edit as Markdown** / **Edit as Checklist**
(Shift+Cmd+M); the choice sticks.

That rule applies to notes made before document types existed, and to files you drop into the
folder by hand: with no recorded kind they are markdown documents. If you have an older note you
want as a real checkbox list, open it and press Shift+Cmd+M once. Until you do, its checkboxes are
still drawn as proper boxes in the rendered view and still tick when you click them, so nothing is
lost either way.

### Organize with categories

Open **Categories…** from the menu bar icon's right-click menu to add, rename, archive, or delete category folders (deleting moves notes to Uncategorized). Archive hides that folder's notes from the menu bar popover; they stay on disk and still show in the note window's navigation panel (at the bottom, marked archived) and in the category picker. To move a note into a different category, use the category dropdown in the note window; it also offers **New Category** to create and move in one step.

### Change the theme

**Preferences > Appearance** has a Dark/Light/System toggle plus two pickers: the theme used in light appearance (Organic Light or Porcelain) and the one used in dark appearance (Organic Dark or Midnight). Changes apply immediately. To make your own, write a JSON theme file and use **Import Theme…**, or drop it into the folder that **Open Themes Folder** reveals and press **Reload**. The format and a full example are in [docs/themes.md](docs/themes.md).

### Change the interface font

**Preferences > Appearance > Interface font** sets the font family and text size used by the app's own UI (popover rows, buttons, settings, the sidebar). Pick the bundled Figtree, the macOS system font, or any installed family, and a size from Small (90%) to Huge (150%); rows and controls grow with the text. The note body has its own separate setting under **Preferences > Notes > Note editor font**. Changes apply to windows and menus opened after the change.

### Change hotkeys

Right-click the menu bar icon > **Preferences > Capture**. Click a shortcut field and press your desired key combination.

### Sync settings across devices

ThoughtQueue keeps two small files in a hidden `.thoughtqueue` folder inside the store folder:
`metadata.json` (facts that cannot be read off the files: whether a note is a checkbox list, and
whether a category folder is archived) and `settings.plist` (see below). Your notes themselves stay
plain, untouched markdown. Delete `metadata.json` and nothing is lost: every note simply falls back
to being classified by its contents, and every folder shows in the popover again.

Settings sync is on by default. ThoughtQueue mirrors your syncable preferences into that hidden `.thoughtqueue/settings.plist` file inside the store folder, so if that folder lives in iCloud, Dropbox, or similar, your other Macs pointed at the same folder pick up the changes (last write wins). Device-local values (the store folder location itself and the working-document path) are never synced. Toggle it off under **Preferences > Storage & Sync > Sync settings via store folder** to keep settings on this Mac only.

### Keep the app up to date

ThoughtQueue checks for new releases about five seconds after launch and then on an interval, and tells you when a newer version is published. Choosing **Update & Restart** downloads the release zip, checks it against the release's published SHA-256 checksum, replaces the installed app, and relaunches. Choosing **Later** does nothing and you won't be asked again until the next scheduled check. If the download or checksum fails, your installed copy is left untouched.

Update checks only run for installed or downloaded copies (for example under `/Applications`). Local development builds from Xcode or `./build.sh` (paths under `DerivedData` or `Build/Products`) never check or prompt, so a newer GitHub release won't interrupt a debug session or overwrite your build product.

Under **Preferences > General > Updates** you'll find the running version, a **Check Now** button, a toggle for automatic checks, and the interval (hourly, every 6 hours, daily, or weekly). If ThoughtQueue is installed somewhere you can't write to, it offers to open the release page instead so you can install it by hand.

## Sync with S3

Notes can sync to any S3-compatible bucket (AWS S3, [RustFS](https://github.com/rustfs/rustfs), [MinIO](https://min.io)). Open **Preferences > Storage & Sync** and fill in:

- **Endpoint**, e.g. `http://localhost:9000` or `https://s3.us-east-1.amazonaws.com`
- **Region** (blank means `us-east-1`), **Bucket**, and an optional **Prefix** folder
- **Access key ID** and **Secret key** (the secret is stored in the Keychain)
- **Path-style** addressing, on by default and required for RustFS and MinIO

Storage modes: **Local** (no sync), **S3** (notes live in a hidden cache and sync to the bucket), **Both** (your folder syncs to the bucket). Sync runs at launch, after edits, on an interval, or on demand.

If a note changed on both sides, nothing is overwritten. The remote copy is parked and a window asks you to keep local, keep remote, or keep both. Details are in [docs/sync.md](docs/sync.md).

To run the integration tests against a real server (skipped by default):

```bash
TEST_RUNNER_TQ_S3_ENDPOINT=http://localhost:9000 \
TEST_RUNNER_TQ_S3_BUCKET=thoughtqueue-test \
TEST_RUNNER_TQ_S3_ACCESS_KEY=... TEST_RUNNER_TQ_S3_SECRET_KEY=... \
xcodebuild -project ThoughtQueue.xcodeproj -scheme ThoughtQueueTests test -only-testing:ThoughtQueueTests/S3IntegrationTests
```

## How it works

ThoughtQueue uses macOS Accessibility APIs (`CGEventTap`) to listen for global hotkeys and simulate keyboard input. Text capture works by simulating Cmd+C, reading the pasteboard, then restoring it. "Open With" destinations either shell out via `Process` (command type) or activate the target app and simulate keystrokes to paste (app-input type) -- no API keys needed either way.

The only network access in the app is the update check: a `HEAD` request to the repo's public `releases/latest` URL, which redirects to the newest tag. No GitHub API, no auth, no telemetry.

Notes are plain `.md` files in a folder you choose (default `~/Documents/ThoughtQueue`); categories are just subfolders. There's no database -- the filesystem is the source of truth, so notes are portable and easy to sync or back up yourself.

## Running tests

```bash
./build.sh        # builds Debug by default
xcodebuild -project ThoughtQueue.xcodeproj -scheme ThoughtQueueTests test
```

## Tech stack

- Swift 5.9, AppKit (no SwiftUI)
- Filesystem-backed note store (plain `.md` files, no database)
- CGEvent for hotkeys and keyboard simulation
- Apple FoundationModels (optional, macOS 26+) for on-device auto-title/auto-category
- XcodeGen for project generation
- No external dependencies

## License

MIT
