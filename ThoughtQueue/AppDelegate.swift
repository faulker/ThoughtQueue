import Cocoa
import os

private let log = Logger(subsystem: "com.thoughtqueue.app", category: "AppDelegate")

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let popoverController = PopoverController()
    private var hotkeyManager: HotkeyManager?
    private var folderWatcher: FolderWatcher?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Skip all launch side effects (modals, hotkeys, watchers) when running under XCTest.
        if NSClassFromString("XCTestCase") != nil { return }

        log.info("ThoughtQueue launching")

        // Apply a stored light/dark override before any window is created (a no-op for the
        // default "system" mode, since NSApp.appearance already starts nil).
        PreferencesManager.applyThemeMode(PreferencesManager.shared.themeMode)
        // Load custom theme files and activate the chosen light/dark palettes.
        ThemeLibrary.shared.reload()
        ThemeLibrary.shared.apply()

        // Show button/icon tooltips almost immediately instead of after the ~1s default (fix #4).
        UserDefaults.standard.set(150, forKey: "NSInitialToolTipDelay")

        setupMainMenu()
        setupStatusItem()

        // Configure the store: use the root the storage mode calls for, or prompt the user on
        // first run. Both paths run synchronously, so the store root is set by the time we return.
        // `applyStoreRoot` also starts the watcher and the settings mirror.
        if PreferencesManager.shared.effectiveStoreURL != nil {
            applyStoreRoot()
        } else {
            promptForStoreFolder()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(syncConfigChanged),
                                               name: .syncConfigDidChange, object: nil)
        // Arm S3 sync triggers (inert in Local mode) and run the launch sync if enabled.
        SyncEngine.shared.start()
        NotificationCenter.default.addObserver(self, selector: #selector(syncConflictsDetected),
                                               name: .syncConflictsDetected, object: nil)

        // Accessibility permission for hotkeys + keyboard simulation.
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
        }

        let hk = HotkeyManager(
            onQuickCapture: { CaptureService.shared.quickCapture() },
            onDetailedCapture: { CaptureService.shared.showDetailedCapture() }
        )
        hk.register()
        hotkeyManager = hk

        observeWindowVisibility()

        // Arm the periodic check, then check once at launch. The delay keeps the network call
        // off the startup path so a slow or offline connection can't stall the menu bar icon.
        UpdateService.shared.startScheduler()
        if PreferencesManager.shared.autoUpdateCheckEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                UpdateService.shared.check(userInitiated: false)
            }
        }
    }

    // MARK: - Activation policy

    /// Watch every window's open/close so the app can appear in the Dock and Cmd-Tab
    /// switcher only while a real window is on screen.
    private func observeWindowVisibility() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(windowVisibilityChanged), name: NSWindow.didBecomeMainNotification, object: nil)
        nc.addObserver(self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: nil)
    }

    @objc private func windowVisibilityChanged(_ notification: Notification) {
        updateActivationPolicy()
    }

    @objc private func windowWillClose(_ notification: Notification) {
        // willClose fires while the window is still in NSApp.windows, so re-check next runloop.
        DispatchQueue.main.async { [weak self] in self?.updateActivationPolicy() }
    }

    /// Promote to a regular app (Dock + Cmd-Tab) while any main-capable window is visible,
    /// and demote back to a menu-bar-only accessory app once they all close. The status
    /// item, popover, capture panel, and toasts are panels/borderless windows that never
    /// become main, so they don't count.
    private func updateActivationPolicy() {
        let hasWindow = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
        let target: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
        guard NSApp.activationPolicy() != target else { return }
        NSApp.setActivationPolicy(target)
        if target == .regular { NSApp.activate(ignoringOtherApps: true) }
    }

    // MARK: - First-run store chooser

    /// Propose a default store folder and let the user confirm or pick another, before
    /// any note is written.
    private func promptForStoreFolder() {
        let prefs = PreferencesManager.shared
        let proposed = prefs.defaultStoreURL

        let alert = NSAlert()
        alert.messageText = "Choose your notes folder"
        alert.informativeText = "ThoughtQueue stores notes as plain markdown files in a folder you own.\n\nProposed: \(proposed.path)"
        alert.addButton(withTitle: "Use Proposed")
        alert.addButton(withTitle: "Choose Another\u{2026}")
        NSApp.activate(ignoringOtherApps: true)

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            try? FileManager.default.createDirectory(at: proposed, withIntermediateDirectories: true)
            prefs.storeURL = proposed
        } else {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.prompt = "Choose"
            panel.directoryURL = proposed.deletingLastPathComponent()
            if panel.runModal() == .OK, let url = panel.url {
                prefs.storeURL = url
            } else {
                // No folder chosen: fall back to the proposed default so the app stays usable.
                try? FileManager.default.createDirectory(at: proposed, withIntermediateDirectories: true)
                prefs.storeURL = proposed
            }
        }
        applyStoreRoot()
    }

    // MARK: - Store root

    /// Points `NoteStore` at the root the current storage mode calls for (the chosen folder, or
    /// the S3 cache in S3-only mode), then restarts the watcher and settings mirror and tells the
    /// UI to reload. The single place the root changes: launch, first-run, Preferences' folder
    /// chooser and storage-mode switches all come through here.
    ///
    /// Switching from a local folder into the S3 cache first seeds the cache with that folder's
    /// notes (merge only, never deletes), so they are carried into the bucket on the next sync.
    func applyStoreRoot() {
        let prefs = PreferencesManager.shared
        guard let newRoot = prefs.effectiveStoreURL else {
            log.error("applyStoreRoot called with no store folder chosen")
            return
        }
        let oldRoot = NoteStore.shared.rootURL
        if prefs.storageMode == .s3, let oldRoot,
           oldRoot.standardizedFileURL.path != newRoot.standardizedFileURL.path {
            do {
                let copied = try SyncEngine.seedCache(from: oldRoot, into: newRoot)
                log.info("Seeded S3 cache with \(copied.count) files")
            } catch {
                log.error("Seeding the S3 cache failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        NoteStore.shared.rootURL = newRoot
        startWatcher()
        // Pull settings from (or seed them into) the new root.
        SettingsSync.shared.start()
        NotificationCenter.default.post(name: .notesDidChange, object: nil)
    }

    /// Re-applies the store root when a storage-mode change moved it.
    @objc private func syncConfigChanged() {
        let current = NoteStore.shared.rootURL?.standardizedFileURL.path
        guard let wanted = PreferencesManager.shared.effectiveStoreURL,
              wanted.standardizedFileURL.path != current else { return }
        applyStoreRoot()
    }

    /// Opens the conflict window when a sync records new conflicts.
    @objc private func syncConflictsDetected() {
        SyncConflictWindowController.shared.present()
    }

    // MARK: - Folder watcher

    func startWatcher() {
        folderWatcher?.stop()
        folderWatcher = nil
        guard let root = NoteStore.shared.rootURL else { return }
        let watcher = FolderWatcher(root: root)
        watcher.start()
        folderWatcher = watcher
    }

    /// Restart the watcher (e.g. after the store folder changes in Preferences).
    func restartWatcher() {
        startWatcher()
    }

    // MARK: - Menus

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "About ThoughtQueue", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""))
        appMenu.addItem(NSMenuItem.separator())
        let prefsItem = NSMenuItem(title: "Preferences\u{2026}", action: #selector(openPreferences), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(NSMenuItem.separator())
        let quitItem = NSMenuItem(title: "Quit ThoughtQueue", action: #selector(handleQuitCommand), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenu.addItem(NSMenuItem.separator())
        // Nil target, same responder-chain dispatch as the View menu item below: turns the
        // caret's line into a task, or flips one that already is.
        let taskItem = NSMenuItem(title: "Toggle Task", action: Selector(("toggleTaskMarker:")), keyEquivalent: "l")
        taskItem.keyEquivalentModifierMask = [.shift, .command]
        taskItem.target = nil
        editMenu.addItem(taskItem)
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        // Nil target: the action is dispatched down the responder chain, so it reaches the note
        // window that's key (and is disabled automatically when no note window is).
        let navigatorItem = NSMenuItem(title: "Show Notes Panel", action: Selector(("toggleNoteNavigator:")), keyEquivalent: "s")
        navigatorItem.keyEquivalentModifierMask = [.control, .command]
        navigatorItem.target = nil
        viewMenu.addItem(navigatorItem)
        // The deliberate escape hatch out of a checklist: a command rather than a button, so a
        // list note's editor stays purely a checkbox list.
        let markdownItem = NSMenuItem(title: "Edit as Markdown",
                                      action: Selector(("toggleChecklistMarkdown:")), keyEquivalent: "m")
        markdownItem.keyEquivalentModifierMask = [.shift, .command]
        markdownItem.target = nil
        viewMenu.addItem(markdownItem)
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Cmd+Q

    /// What the app menu's Quit command should do.
    enum QuitDecision: Equatable {
        case quit
        case confirmThenQuit
        case closeFrontWindow
        case ignore
    }

    /// Decide what Quit does. Only the Cmd+Q keystroke follows the preference; clicking the menu
    /// item is already deliberate and always quits.
    static func quitDecision(action: CmdQAction, confirm: Bool, fromKeyboard: Bool) -> QuitDecision {
        guard fromKeyboard else { return .quit }
        switch action {
        case .quit: return confirm ? .confirmThenQuit : .quit
        case .closeNote: return .closeFrontWindow
        case .nothing: return .ignore
        }
    }

    /// The app menu's Quit item. Dock Quit, logout and the updater call `terminate` directly and
    /// never come through here.
    @objc private func handleQuitCommand() {
        let prefs = PreferencesManager.shared
        switch Self.quitDecision(action: prefs.cmdQAction, confirm: prefs.confirmQuit,
                                 fromKeyboard: NSApp.currentEvent?.type == .keyDown) {
        case .quit: NSApp.terminate(nil)
        case .confirmThenQuit: confirmQuit()
        case .closeFrontWindow: closeFrontWindow()
        case .ignore: break
        }
    }

    /// Save open notes on every kind of quit (Cmd+Q, menu, Dock, logout, update). A note that
    /// cannot be saved stops the quit unless the user chooses to lose its changes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let failed = NoteWindowController.saveAllBeforeQuit()
        guard !failed.isEmpty else { return .terminateNow }
        log.error("Could not save \(failed.count) notes before quitting")
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Some changes could not be saved"
        alert.informativeText = failed.joined(separator: "\n")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit Anyway")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    /// Ask before quitting, with a checkbox that turns the question off.
    private func confirmQuit() {
        let alert = NSAlert()
        alert.messageText = "Quit ThoughtQueue?"
        alert.informativeText = "Capture hotkeys and sync stop until you open it again."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don\u{2019}t ask again"
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if alert.suppressionButton?.state == .on { PreferencesManager.shared.confirmQuit = false }
        NSApp.terminate(nil)
    }

    /// Close whichever window is in front, or the popover. Does nothing when neither is open.
    private func closeFrontWindow() {
        let candidates = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 }
        if let window = candidates.first(where: { $0.styleMask.contains(.closable) }) {
            window.performClose(nil)
        } else {
            popoverController.close()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        if let button = item.button {
            button.image = makeMenuBarIcon()
            button.action = #selector(handleClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.target = self
            ReviewToast.shared.anchorButton = button
            // While the popover is up it owns presses on the button, so the second click of a
            // double-click arrives here rather than through `handleClick`.
            popoverController.statusButton = button
            popoverController.onStatusDoubleClick = { [weak self] in self?.openWorkingDocument() }
        }
    }

    private func makeMenuBarIcon() -> NSImage {
        let size: CGFloat = 18
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let s = rect.size.width
            let inset = s * 0.08
            let outlineRect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
            let path = NSBezierPath(roundedRect: outlineRect, xRadius: s * 0.18, yRadius: s * 0.18)
            NSColor.controlTextColor.setStroke()
            path.lineWidth = 1.2
            path.stroke()

            let font = NSFont(name: "Georgia-Bold", size: s * 0.45) ?? NSFont.systemFont(ofSize: s * 0.45, weight: .heavy)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.controlTextColor]
            let quote = NSAttributedString(string: "\u{201C}\u{201D}", attributes: attrs)
            let strSize = quote.size()
            quote.draw(at: NSPoint(x: (s - strSize.width) / 2, y: (s - strSize.height) / 2))
            return true
        }
        image.isTemplate = true
        return image
    }

    /// What a click on the menu bar icon should do.
    enum StatusItemAction: Equatable {
        case contextMenu
        case workingDocument
        case popover
    }

    /// Route a menu bar click by event type and click count. Pure so the routing is testable
    /// without synthesizing NSEvents.
    ///
    /// The single-click action is deliberately not deferred waiting on a possible second click:
    /// that would add `NSEvent.doubleClickInterval` of lag to every popover open. Instead the
    /// first click of a double opens the popover as usual. Its second press normally never
    /// reaches this method: the open popover's event monitor claims it and routes it through
    /// `PopoverController.statusClickWhileOpen`. The `clickCount >= 2` branch here covers a
    /// double-click that arrives with the popover already closed.
    static func statusItemAction(eventType: NSEvent.EventType, clickCount: Int) -> StatusItemAction {
        if eventType == .rightMouseUp { return .contextMenu }
        return clickCount >= 2 ? .workingDocument : .popover
    }

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        switch Self.statusItemAction(eventType: event.type, clickCount: event.clickCount) {
        case .contextMenu:
            showContextMenu()
        case .workingDocument:
            popoverController.close()
            openWorkingDocument()
        case .popover:
            popoverController.toggle(relativeTo: sender.bounds, of: sender)
        }
    }

    /// Open a window on the note set as the working document. When none is set, or its file is
    /// missing, show a picker to choose one instead. The stored preference is only replaced if
    /// the user picks a note, because a missing file may come back (cloud drive, sync).
    func openWorkingDocument() {
        if let note = NoteStore.shared.workingDocumentNote {
            NoteWindowController.show(note: note)
            return
        }
        if PreferencesManager.shared.workingDocumentURL != nil {
            log.warning("Working document missing")
            WorkingDocumentPickerWindowController.show(message: "Working document is missing. Choose another")
        } else {
            WorkingDocumentPickerWindowController.show(message: "Choose a working document")
        }
    }

    private func showContextMenu() {
        guard let statusItem = statusItem else { return }
        let menu = buildContextMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    /// Supplies the open sync conflicts for the menu. Replaceable so tests need no sync state.
    var openConflictsProvider: () -> [SyncState.Conflict] = { MainActor.assumeIsolated { SyncEngine.shared.openConflicts() } }

    /// The right-click menu. Built separately from showing it so its contents are testable.
    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        // Items dispatch up the responder chain to this delegate, as they always have, so
        // enablement is ours to set rather than AppKit's to infer.
        menu.autoenablesItems = false
        menu.addItem(NSMenuItem(title: "Categories\u{2026}", action: #selector(openCategoryManager), keyEquivalent: ""))
        let folderItem = NSMenuItem(title: "Open Notes Folder", action: #selector(openStoreFolder), keyEquivalent: "")
        // Nothing to reveal until the store root is known (first run, before the chooser).
        folderItem.isEnabled = NoteStore.shared.rootURL != nil
        menu.addItem(folderItem)
        if PreferencesManager.shared.storageMode != .local {
            menu.addItem(NSMenuItem.separator())
            menu.addItem(NSMenuItem(title: "Sync Now", action: #selector(syncNow), keyEquivalent: ""))
            if !openConflictsProvider().isEmpty {
                menu.addItem(NSMenuItem(title: "Resolve Sync Conflicts\u{2026}", action: #selector(openSyncConflicts), keyEquivalent: ""))
            }
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Preferences\u{2026}", action: #selector(openPreferences), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApp.terminate), keyEquivalent: "q"))
        return menu
    }

    @objc private func openCategoryManager() {
        CategoryManagerWindowController.shared.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Reveal the store folder in Finder: the directory holding every note file.
    @objc func openStoreFolder() {
        guard let root = NoteStore.shared.rootURL else {
            ToastWindow.show(message: "No notes folder set")
            return
        }
        guard FileManager.default.fileExists(atPath: root.path) else {
            ToastWindow.show(message: "Notes folder is missing")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([root])
    }

    /// Runs a sync immediately (menu item).
    @objc func syncNow() {
        MainActor.assumeIsolated { SyncEngine.shared.syncNow() }
    }

    /// Opens the conflict window (menu item).
    @objc func openSyncConflicts() {
        SyncConflictWindowController.shared.present()
    }

    @objc private func openPreferences() {
        PreferencesWindowController.shared.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
