# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build & Test Commands

```bash
# Generate Xcode project (required after changing project.yml or adding/removing files)
xcodegen generate

# Build
xcodebuild -project ThoughtQueue.xcodeproj -scheme ThoughtQueue -configuration Debug build

# Run tests
xcodebuild -project ThoughtQueue.xcodeproj -scheme ThoughtQueueTests test

# Or open in Xcode
open ThoughtQueue.xcodeproj
```

After adding or removing Swift source files, re-run `xcodegen generate` to update the xcodeproj.

Releases (macOS and Android together, one GitHub release) are built by `.github/workflows/release.yml` (tag push `v*` or manual run with a version bump). The version lives in `ThoughtQueue/Info.plist`; the workflow overwrites it from the tag. See the Releasing section of `README.md` for the secrets it uses.

## Architecture

**ThoughtQueue** is a macOS menu bar app (LSUIElement) for capturing text snippets and sending them to Claude Desktop. Swift + AppKit, no external dependencies.

The Android app in `android/` (Kotlin/Compose) mirrors `Store/` and `Sync/` package by package; see `android/README.md`. Any change to the on-disk or sync format (`metadata.json`, `sync-state.json`, synced-key rules) must be made in both apps.

### Core flow

1. User selects text in any app, hits a global hotkey
2. `HotkeyManager` (CGEventTap) fires, calls `CaptureService`
3. `CaptureService` simulates Cmd+C to grab selection, stores in SQLite via `DatabaseManager`
4. User later clicks "Open" on an entry
5. `ClaudeIntegration` activates Claude Desktop, simulates Cmd+Shift+O (new chat) then Cmd+V (paste)

### Key patterns

- **Singletons** for all services: `DatabaseManager.shared`, `CaptureService.shared`, `ClaudeIntegration.shared`, `PreferencesManager.shared`, `UpdateService.shared`, `SyncEngine.shared`
- **NotificationCenter** with `.notesDidChange` for UI synchronization across all views
- **Raw SQLite3 C API** (no ORM), database at `~/Library/Application Support/ThoughtQueue/thoughtqueue.db`
- **Document type is metadata, never inference**: `Store/NoteMetadata.swift` (`NoteMetadataStore`) keeps a `.thoughtqueue/metadata.json` sidecar in the store root, keyed by store-relative path, recording each note's `NoteDocType` (`.markdown` / `.checklist`) and each category folder's archive flag and preset color (`CategoryColor`, read through `Theme.categoryColor(for:)`, falling back to a hash tint that matches Android's). `NoteStore.docType(of:)` is the one resolver, and content is never consulted: no recorded type means `.markdown`. `TaskList.isChecklist` survives only to decide whether to *offer* the Shift+Cmd+M conversion. This is deliberate and was a bug fix: two notes that are both nothing but `- [ ]` lines can be one person's packing list and another's scratch pad, so no rule over the bytes can tell them apart, and inferring meant typing a checkbox into a scratch note silently converted it on the next open. `createNote(..., docType:)` records it ("+ List" is `.checklist`, "+ Add" and capture are `.markdown`), rename/move/delete/category edits remap or drop the key, and Shift+Cmd+M writes the user's choice. A folder is archived only when `NoteStore.setArchived` records it (a folder named "Archive" is just a name); `visibleNotes()` is what the popover lists, while `allNotes()` stays complete. `NoteMetadataStore.key(for:root:)` normalizes both sides itself (symlinks resolved, leading `/private` stripped textually) because `standardizedFileURL` only strips that prefix for a path that still exists, and keys are computed for files that have just moved.
- **S3 sync** (`Sync/`): `SyncEngine` runs three-way syncs of the store root against an `ObjectStore` (`S3Client`), `SyncPlanner` is the pure decision table, conflicts are parked, never auto-resolved. Sync state is per device and lives outside the notes folder. Design, rules, and the opt-in integration test: `docs/sync.md`.
- **Pure helpers** in `Store/`: `FuzzySearch.swift`, `TaskList.swift`, `RelativeTime.swift`, and `NoteStats.swift` are dependency-free statics (no filesystem, no UI) so they are directly unit-testable. `TaskList` owns all task-line parsing and rewriting, kept surgical so a toggle preserves bullets, indentation, trailing content, and CRLF endings. `RelativeTime` formats a note's `modifiedAt` as a compact phrase (`just now`, `5m ago`, `yesterday`). `NoteStats` counts words, characters, and lines, and builds the note window's status-bar captions.
- **CGEvent** for both hotkey capture and keyboard simulation, requires Accessibility permission, app is non-sandboxed

<!-- TODO: the DatabaseManager / ClaudeIntegration / SQLite lines above are stale. The store is filesystem-backed (`NoteStore`, plain `.md` files under the store folder); Claude Desktop is one preset of `OpenWithService`. -->

### UI layers

- **Left-click menu bar icon**: `PopoverController` shows searchable note rows with quick actions, "+ Add", and "+ List" (a new note pre-filled with one empty checkbox item). Notes in archived folders are omitted (`NoteStore.visibleNotes()`). Each row shows a relative last-updated time (`RelativeTime`). When the list is grouped by category, `NoteRowView` hides the per-row category caption. Deleting confirms inline inside `NoteRowView` (the action strip swaps for a "Delete?" prompt, auto-cancelling on mouse-out or after a few seconds), never via a modal alert
- **Double-click menu bar icon**: Opens the working document in a note window, or `WorkingDocumentPickerWindowController` to choose one when none is set or its file is missing. The first click opens the popover; the popover is `.applicationDefined` (not `.transient`, which swallowed the second click) and its local event monitor claims presses on the status button, routed by the pure `PopoverController.statusClickWhileOpen`. The popover's list order is `PreferencesManager.popoverSort` (last edited or grouped by category via `NoteSorting.grouped`), flippable per showing from the header button.
- **Right-click menu bar icon**: Context menu with Categories, Open Notes Folder (reveals the store root in Finder), Preferences, Quit. Built by `AppDelegate.buildContextMenu()` separately from showing it, so its contents are testable; `autoenablesItems` is off because items dispatch up the responder chain.
- **CategoryManagerWindowController**: Singleton window for adding, renaming, archiving, and deleting category folders (delete moves notes to Uncategorized; archive hides the folder's notes from the popover only). Opened from the right-click menu.
- **NoteWindowController**: The single note window for creating, viewing, and editing a note (inline editable title + category dropdown, view/edit toggle, bottom status bar). The status bar shows the note kind and line count (or checklist progress) on the left, and word count, character count, and relative last-updated time on the right. Used by "+ Add Note" and detailed capture alike. Its content is an `NSSplitViewController`: `NoteNavigatorViewController` in a collapsible sidebar item (hidden by default, toggled from the header or Ctrl+Cmd+S) plus `NoteEditorViewController`. Reach the editor from a window via `NSWindow.noteEditor`. After a save, the editor re-reads the note from disk so `modifiedAt` stays current.
- **Checkbox lists**: a list note (`NoteStore.docType(of:)` is `.checklist`, which only "+ List" or Shift+Cmd+M ever makes it) is presented by `ChecklistViewController`, a stack of live row views, *instead of* the markdown text view. It is not an edit mode: there is no view/edit toggle on a list note, boxes are always clickable, and each item is its own `NSTextField`. `NoteEditorViewController.ContentMode` (`checklist` / `rendered` / `raw`) is chosen by `desiredMode(honoringStartInEditMode:)`, where checklist outranks `startInEditMode` and ignores the `noteEditMode` preference entirely. View > Edit as Markdown / Edit as Checklist (Shift+Cmd+M, `toggleChecklistMarkdown:`) *records* the new type and sets `forceMarkdownForSession` so the view drops straight to raw; the type outlives the window, the session flag does not.
- **A category change must not blank a list**: `NoteStore.move`/`rename` post `.notesDidChange` from inside the store, i.e. before `applyNoteChange` swaps the new URL into the editor, so for that instant `note.url` names a file that no longer exists. `onNotesChangedExternally` bails out when the file is missing rather than resyncing against an empty read (which used to leave the window blank until it was reopened).
- **Row round-trip**: `Store/TaskListRows.swift` decomposes a body into `TaskList.Row` values and back. Only edited lines are rewritten, and `row(from:)` re-serializes its own candidate and falls back to `.other` on any mismatch, so `body(from: rows(from: s)) == s` holds for every input (fuzz-tested). That is what lets ticking one box leave the rest of the file byte-identical, CRLF included.
- **Mixed prose+task notes keep the old path**: `MarkdownRenderer` stamps `.tqTaskSourceLine` / `.tqTaskCheckbox`, `ModeSwitchingTextView.taskHit(at:)` hit-tests and swallows the click ahead of edit activation, and `NoteEditorViewController.toggleTask(onSourceLine:)` rewrites via `TaskList`, guarded by `renderedBody`. This also serves lists longer than `ChecklistViewController.maxRows`, which fall back to rendered markdown.
- The note window's text view is deliberately TextKit 1 (`ModeSwitchingTextView(usingTextLayoutManager: false)`): the renderer emits `NSTextTable` blocks that only TextKit 1 lays out, and checkbox hit testing needs `NSLayoutManager` geometry.
- **Code**: `MarkdownRenderer` tracks fenced blocks (closing fence must match the opening marker, unclosed runs to the end); each source line, fences included, stays one paragraph so `.tqTaskSourceLine` mapping holds, and a block shares one `NSTextTableBlock` filled with `Theme.codeBackground`. Inline code comes from `.inlinePresentationIntent` `.code`. Rendered view overlays a copy button on each fenced block (top-right) and inline span (just after the code); payloads are stamped as `.tqFencedCode` / `.tqInlineCode` and collected by `MarkdownRenderer.copyTargets(in:)`.
- **Multi-cursor**: NSTextView keeps only the first of several zero-length selections, so `ModeSwitchingTextView` holds its own `multiCursors` list (recorded in `setSelectedRanges`, plus a near-vertical Option-drag), draws the extra carets itself, and routes edits and moves through the pure `MultiCursorEditing` as one undo group.
- **Move list to list note**: the text view's context menu (`textView(_:menu:for:at:)`) offers it on a task line; `TaskList.taskBlock(in:around:)` finds the block and `moveListToNewNote(onSourceLine:)` creates a `.checklist` note and removes the lines.
- **NoteNavigatorViewController**: The note window's navigation panel. Source-list outline of notes grouped by category with a fuzzy search field; each note row shows a trailing relative last-updated time. Selecting a note retargets the same window via `NoteEditorViewController.load(note:)`, unless that note already has its own window (which is focused via `NoteWindowController.focus`, including deminiaturize and `.moveToActiveSpace`). Archived folders sort last (`NoteStore.navigatorCategories()`) and show a dimmed header plus an archive-box glyph. The "+" button and right-click menu create a note or list in the same window (`onCreateNote`). Right-click a note to set or unset the working document; only an in-app delete or an explicit unset clears it, never a missing file. It loads its tree in `viewDidLoad`, so the panel is never blank even if AppKit puts it on screen before the first explicit `reload()`.

Window levels stack deliberately: pinned note windows sit at `NoteWindowController.pinnedLevel` (`.normal` + 1), Preferences one step above that (`PreferencesWindowController.level`), and both stay below `.floating` so other apps' annotation overlays are not covered.

### Visual design ("Organic" theme)

`Theme.swift` is the single source of truth for color tokens (resolved through the active theme palettes, see Themes below, so they track appearance and theme changes automatically), plus the bundled Figtree body font (`Theme.body`) and Georgia accent font (`Theme.heading`). `ThemedControls.swift` holds the reusable custom-drawn controls built on those tokens: `ThemedButton` (filled/outlined pill buttons), `ThemedSearchField` (flat pill search input), `SegmentedPillControl` (two-way toggle, e.g. the editor font quick-picker), `ThemedCheckbox` (custom-drawn checkbox used by the checklist rows; drawn in `draw(_:)` rather than `updateLayer()` because it strokes a box and a tick, and its checkmark path is flip-aware). The drawing itself lives in `CheckboxGlyph`, shared with `MarkdownRenderer`'s `CheckboxAttachmentCell` so a checkbox in rendered markdown is the same box as one in a list, not the small `\u{2610}` glyph it used to be. It is an attachment *cell* rather than a baked image so `Theme`'s light/dark pairs resolve on each redraw; `MarkdownRenderer.checkboxPlaceholder` is the two-unit string it occupies (`\u{FFFC} `), the same width as the glyph, so gutter offsets are unchanged. New UI should pull colors/fonts from `Theme` rather than system colors, except where a control's native chrome is left as-is deliberately (e.g. `NSPopUpButton`, native checkboxes, and `NoteNavigatorViewController`'s `NSSearchField`, which tests drive directly).

The interface font is user-configurable: `PreferencesManager.uiFontFamily` (nil = bundled Figtree, `Theme.systemFamily` = system font, otherwise an installed family) and `uiFontScale` feed `Theme.body`/`Theme.heading`, and `Theme.metric(_:)` scales layout constants (row heights, control heights) by the same factor so bigger text doesn't clip. Changing either posts `.uiFontDidChange`; views pick the new font up as they are rebuilt (the popover rebuilds on every open).

Figtree ships in `ThoughtQueue/Resources/Fonts/Figtree.ttf` (a variable font; `Theme.body` addresses its named weight instances directly, e.g. `Figtree-SemiBold`) and is registered automatically via `ATSApplicationFontsPath` in Info.plist — no manual registration code needed.

**Themes**: `Theme`'s color tokens are dynamic colors that look up `Theme.lightPalette` / `Theme.darkPalette` (`ThemePalette` values, `Views/ThemePalette.swift`) at draw time. `ThemeLibrary` (`Services/ThemeLibrary.swift`) holds the built-ins (Organic Light, Porcelain, Organic Dark, Midnight) plus custom JSON files from `~/Library/Application Support/ThoughtQueue/Themes`, and `apply()` pushes `PreferencesManager.lightThemeID`/`darkThemeID` into `Theme` and redraws every window. Add a color token by adding a `ThemePalette` field, a `colorKeys` entry, a value in every built-in, and a line in `docs/themes.md` (a test decodes that file's example).

Appearance (Dark/Light/System) is a Preferences toggle backed by `PreferencesManager.themeMode`; its setter is the single place that pushes the choice onto `NSApp.appearance` (`PreferencesManager.applyThemeMode`), also called once at launch from `AppDelegate` to restore a non-default choice.

### Cmd+Q

`PreferencesManager.cmdQAction` (quit, close front window, nothing) and `confirmQuit` (on by default) apply only to the keystroke, through `AppDelegate.quitDecision`. Menu clicks, Dock quit and the updater always quit. Every quit saves open notes first (`applicationShouldTerminate`), and asks before losing a note that cannot be saved.

Tests run inside the real app and share its UserDefaults, so any test that writes a preference must save and restore it.

### Auto-update

`UpdateService` checks GitHub Releases at launch and on a preference-controlled interval (skipped for local Xcode / `build.sh` products under `DerivedData` or `Build/Products`). The check is a `HEAD` against the public `releases/latest` URL whose 302 redirect carries the version tag: deliberately **not** the GitHub API, so there is no auth or rate limit. Updating downloads the release zip, verifies it against the release's `checksums-sha256.txt` asset, validates the unpacked bundle's id and version, then hands the swap to a detached shell script that waits for the app to exit before replacing it and relaunching. Version math and checksum parsing are pure statics so they are testable without the network.

### Default hotkeys

- Cmd+Shift+B: Quick capture (instant save to Uncategorized)
- Cmd+Shift+Option+B: Detailed capture (overlay with edit + category picker)

Hotkeys are customizable via Preferences and stored in UserDefaults.

### Claude Desktop integration

Bundle ID: `com.anthropic.claudefordesktop`. Integration uses keyboard simulation (CGEvent), not APIs. The `claude://` URL scheme only activates the app without parameters.

## Model Selection

Choose the model based on the task in this codebase:

- **Claude Fable 5** (`claude-fable-5`): CGEvent hotkey/keyboard-simulation logic, Accessibility permission and non-sandboxed edge cases, Claude Desktop integration timing bugs, and any tricky AppKit event handling.
- **Claude Opus 4.8** (`claude-opus-4-8`): default for features spanning services, new capture flows, or changes touching multiple UI layers (popover, main window, note window).
- **Claude Sonnet 5** (`claude-sonnet-5`): routine SwiftUI/AppKit tweaks, SQLite query changes, small bug fixes, and test updates.
- **Claude Haiku 4.5** (`claude-haiku-4-5`): quick lookups, doc edits, and boilerplate like new Preferences fields.
