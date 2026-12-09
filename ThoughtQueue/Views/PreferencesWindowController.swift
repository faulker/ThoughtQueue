import Cocoa
import UniformTypeIdentifiers

/// Wraps a closure so it can be a target/action for an NSButton. Hold a strong reference
/// for the button's lifetime (NSButton.target is weak).
private final class ActionTrampoline: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func fire() { handler() }
}

/// Settings window, split into toolbar panes (`Pane`): General (login, Cmd+Q, updates),
/// Appearance (themes, interface font), Notes (open behavior, editor font, open-with),
/// Capture (hotkeys, toast, auto-intel), and Storage & Sync.
final class PreferencesWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    static let shared = PreferencesWindowController()

    private let quickRecorder = ShortcutRecorderView()
    private let detailedRecorder = ShortcutRecorderView()
    private let startAtLoginCheckbox = NSButton(checkboxWithTitle: "Start ThoughtQueue at login", target: nil, action: nil)
    private let autoIntelCheckbox = NSButton(checkboxWithTitle: "Auto title & categorize (on-device)", target: nil, action: nil)
    private let alwaysOnTopCheckbox = NSButton(checkboxWithTitle: "Keep note windows on top of other windows", target: nil, action: nil)
    private let syncSettingsCheckbox = NSButton(checkboxWithTitle: "Sync settings via store folder (across devices)", target: nil, action: nil)
    private let storePathLabel = NSTextField(labelWithString: "")
    private let clickBehaviorPopup = NSPopUpButton()
    private let noteEditModePopup = NSPopUpButton()
    private let cmdQPopup = NSPopUpButton()
    private let popoverSortPopup = NSPopUpButton()
    private let confirmQuitCheckbox = NSButton(checkboxWithTitle: "Ask before quitting", target: nil, action: nil)
    private let editorFontLabel = NSTextField(labelWithString: "")
    private let uiFontPopup = NSPopUpButton()
    private let uiFontSizePopup = NSPopUpButton()
    /// Family value for each `uiFontPopup` row: `nil` = bundled Figtree, `Theme.systemFamily` =
    /// system font, otherwise an installed family name.
    private var uiFontFamilyChoices: [String?] = []
    private let themeToggle = SegmentedPillControl(titles: ["Dark", "Light", "System"])
    private let lightThemePopup = NSPopUpButton()
    private let darkThemePopup = NSPopUpButton()
    /// Load errors for custom theme files, one per line; hidden when every file loaded.
    private let themeFailuresLabel = NSTextField(wrappingLabelWithString: "")
    private let timeoutField = NSTextField()
    private let openWithTable = NSTableView()
    private let updateVersionLabel = NSTextField(labelWithString: "")
    private let updateStatusLabel = NSTextField(labelWithString: "")
    private let checkNowButton = NSButton(title: "Check Now", target: nil, action: nil)
    private let autoUpdateCheckbox = NSButton(checkboxWithTitle: "Automatically check for updates", target: nil, action: nil)
    private let updateIntervalPopup = NSPopUpButton()

    private let chooseStoreButton = NSButton(title: "Choose\u{2026}", target: nil, action: nil)
    private let storeNoteLabel = NSTextField(wrappingLabelWithString: "")
    private let storageModePopup = NSPopUpButton()
    private let endpointField = NSTextField()
    private let regionField = NSTextField()
    private let bucketField = NSTextField()
    private let prefixField = NSTextField()
    private let accessKeyField = NSTextField()
    private let secretField = NSSecureTextField()
    private let pathStyleCheckbox = NSButton(checkboxWithTitle: "Path-style addressing (RustFS, MinIO)", target: nil, action: nil)
    private let testConnectionButton = NSButton(title: "Test Connection", target: nil, action: nil)
    private let testResultLabel = NSTextField(wrappingLabelWithString: "")
    private let syncOnChangeCheckbox = NSButton(checkboxWithTitle: "Sync after changes", target: nil, action: nil)
    private let syncAtLaunchCheckbox = NSButton(checkboxWithTitle: "Sync at launch", target: nil, action: nil)
    private let syncOnIntervalCheckbox = NSButton(checkboxWithTitle: "Sync every", target: nil, action: nil)
    private let syncIntervalPopup = NSPopUpButton()
    private let syncNowButton = NSButton(title: "Sync Now", target: nil, action: nil)
    private let syncStatusLabel = NSTextField(wrappingLabelWithString: "")
    /// Controls that only matter when S3 is in use; disabled in Local mode.
    private var s3Controls: [NSControl] = []
    private var syncStatusObserver: NSObjectProtocol?

    private var openWithActions: [OpenWithAction] = []

    /// Every pane opens at this size; a pane taller than this scrolls rather than growing the
    /// window off a small display.
    static let contentSize = NSSize(width: 520, height: 640)

    /// Preferences always floats above the app's other windows. One step above
    /// `NoteWindowController.pinnedLevel` so a pinned note can't bury it, and still below
    /// `.floating`, which annotation overlays from other apps (Quillbot) use.
    static let level = NSWindow.Level(rawValue: NoteWindowController.pinnedLevel.rawValue + 1)

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: PreferencesWindowController.contentSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "ThoughtQueue Preferences"
        window.minSize = NSSize(width: 520, height: 400)
        window.level = PreferencesWindowController.level
        // Reopening from the menu bar while the user is on another desktop should bring the
        // window to them rather than switching Spaces.
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.center()
        self.init(window: window)
        openWithActions = PreferencesManager.shared.openWithActions
        setupUI()
    }

    /// The window's panes, in toolbar order. Each is a scrolling column of sections.
    enum Pane: Int, CaseIterable {
        case general, appearance, notes, capture, sync

        var title: String {
            switch self {
            case .general: return "General"
            case .appearance: return "Appearance"
            case .notes: return "Notes"
            case .capture: return "Capture"
            case .sync: return "Storage & Sync"
            }
        }

        /// SF Symbol shown in the toolbar.
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .appearance: return "paintpalette"
            case .notes: return "note.text"
            case .capture: return "keyboard"
            case .sync: return "arrow.triangle.2.circlepath"
            }
        }
    }

    /// Builds one pane per `Pane` and hosts them in a toolbar-style tab view, the standard macOS
    /// Settings layout, so no single page has to hold every section.
    private func setupUI() {
        var stacks: [Pane: NSStackView] = [:]
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for pane in Pane.allCases {
            let (view, stack) = makePaneView()
            stacks[pane] = stack
            let controller = NSViewController()
            controller.view = view
            controller.preferredContentSize = PreferencesWindowController.contentSize
            let item = NSTabViewItem(viewController: controller)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
        }
        window?.toolbarStyle = .preference
        window?.contentViewController = tabs
        window?.setContentSize(PreferencesWindowController.contentSize)
        window?.center()

        for checkbox in [autoIntelCheckbox, alwaysOnTopCheckbox, syncSettingsCheckbox, startAtLoginCheckbox, autoUpdateCheckbox] {
            checkbox.font = Theme.body(12.5)
        }

        // General: launch, quitting, updates
        let general = stacks[.general]!
        general.addArrangedSubview(sectionLabel("Startup"))
        startAtLoginCheckbox.state = PreferencesManager.shared.startAtLogin ? .on : .off
        startAtLoginCheckbox.target = self
        startAtLoginCheckbox.action = #selector(startAtLoginToggled)
        general.addArrangedSubview(startAtLoginCheckbox)
        // Cmd+Q behavior
        general.addArrangedSubview(sectionLabel("When pressing Cmd+Q"))
        cmdQPopup.addItems(withTitles: Self.cmdQChoices.map(\.title))
        cmdQPopup.target = self
        cmdQPopup.action = #selector(cmdQActionChanged)
        general.addArrangedSubview(cmdQPopup)
        confirmQuitCheckbox.font = Theme.body(13)
        confirmQuitCheckbox.target = self
        confirmQuitCheckbox.action = #selector(confirmQuitToggled)
        general.addArrangedSubview(confirmQuitCheckbox)
        refreshCmdQControls()

        // Updates
        general.addArrangedSubview(sectionLabel("Updates"))
        updateVersionLabel.stringValue = "ThoughtQueue \(UpdateService.currentVersion())"
        updateVersionLabel.font = Theme.body(12)
        updateVersionLabel.textColor = Theme.textSecondary
        checkNowButton.bezelStyle = .rounded
        checkNowButton.target = self
        checkNowButton.action = #selector(checkNow)
        general.addArrangedSubview(row([updateVersionLabel, checkNowButton]))

        updateStatusLabel.font = Theme.body(12)
        updateStatusLabel.textColor = Theme.textSecondary
        updateStatusLabel.lineBreakMode = .byTruncatingTail
        // A network error message can be arbitrarily long; truncate rather than stretch the
        // fixed-width window.
        updateStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if UpdateService.isLocalDevelopmentBuild() {
            updateStatusLabel.stringValue = UpdateService.UpdateError.localDevelopmentBuild.localizedDescription
                ?? "Local development build"
            checkNowButton.isEnabled = false
            autoUpdateCheckbox.isEnabled = false
            updateIntervalPopup.isEnabled = false
        } else {
            updateStatusLabel.stringValue = Self.lastCheckedText(PreferencesManager.shared.lastUpdateCheckAt)
        }
        general.addArrangedSubview(updateStatusLabel)

        autoUpdateCheckbox.state = PreferencesManager.shared.autoUpdateCheckEnabled ? .on : .off
        autoUpdateCheckbox.target = self
        autoUpdateCheckbox.action = #selector(autoUpdateToggled)
        general.addArrangedSubview(autoUpdateCheckbox)

        updateIntervalPopup.addItems(withTitles: UpdateService.intervalChoices.map(\.title))
        updateIntervalPopup.target = self
        updateIntervalPopup.action = #selector(updateIntervalChanged)
        selectUpdateInterval()
        if !UpdateService.isLocalDevelopmentBuild() {
            updateIntervalPopup.isEnabled = PreferencesManager.shared.autoUpdateCheckEnabled
        }
        general.addArrangedSubview(row([fixedLabel("Check", 50), updateIntervalPopup]))

        // Appearance: theme and interface font
        let appearance = stacks[.appearance]!
        appearance.addArrangedSubview(sectionLabel("Theme"))
        themeToggle.select(themeToggleIndex(for: PreferencesManager.shared.themeMode))
        themeToggle.onSelect = { index in
            PreferencesManager.shared.themeMode = [.dark, .light, .system][index]
        }
        appearance.addArrangedSubview(themeToggle)
        lightThemePopup.target = self
        lightThemePopup.action = #selector(lightThemeChanged)
        darkThemePopup.target = self
        darkThemePopup.action = #selector(darkThemeChanged)
        appearance.addArrangedSubview(row([fixedLabel("Light:", 60), lightThemePopup]))
        appearance.addArrangedSubview(row([fixedLabel("Dark:", 60), darkThemePopup]))
        let importThemeBtn = NSButton(title: "Import Theme\u{2026}", target: self, action: #selector(importTheme))
        importThemeBtn.bezelStyle = .rounded
        let openThemesBtn = NSButton(title: "Open Themes Folder", target: self, action: #selector(openThemesFolder))
        openThemesBtn.bezelStyle = .rounded
        let reloadThemesBtn = NSButton(title: "Reload", target: self, action: #selector(reloadThemes))
        reloadThemesBtn.bezelStyle = .rounded
        appearance.addArrangedSubview(row([importThemeBtn, openThemesBtn, reloadThemesBtn]))
        themeFailuresLabel.font = Theme.body(11)
        themeFailuresLabel.textColor = Theme.danger
        themeFailuresLabel.preferredMaxLayoutWidth = PreferencesWindowController.contentSize.width - 40
        appearance.addArrangedSubview(themeFailuresLabel)
        refreshThemeControls()

        // Interface font (the app's own chrome, not the note body)
        appearance.addArrangedSubview(sectionLabel("Interface font"))
        setupUIFontControls()
        appearance.addArrangedSubview(row([fixedLabel("Font:", 60), uiFontPopup]))
        appearance.addArrangedSubview(row([fixedLabel("Size:", 60), uiFontSizePopup]))
        let uiFontHint = NSTextField(labelWithString: "Applies to windows and menus opened after the change.")
        uiFontHint.font = Theme.body(11)
        uiFontHint.textColor = Theme.textSecondary
        uiFontHint.lineBreakMode = .byTruncatingTail
        uiFontHint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        appearance.addArrangedSubview(uiFontHint)

        // Notes: how notes open and look, and external editors
        let notes = stacks[.notes]!
        notes.addArrangedSubview(sectionLabel("When clicking a note"))
        clickBehaviorPopup.addItems(withTitles: ["Render markdown", "Edit raw", "Run open command"])
        clickBehaviorPopup.target = self
        clickBehaviorPopup.action = #selector(clickBehaviorChanged)
        selectClickBehavior()
        notes.addArrangedSubview(clickBehaviorPopup)

        // Note editor edit-mode behavior
        notes.addArrangedSubview(sectionLabel("When opening a note"))
        noteEditModePopup.addItems(withTitles: ["Double-click to edit", "Single click to edit", "Always in edit mode"])
        noteEditModePopup.target = self
        noteEditModePopup.action = #selector(noteEditModeChanged)
        selectNoteEditMode()
        notes.addArrangedSubview(noteEditModePopup)

        // Menu bar popover list order
        notes.addArrangedSubview(sectionLabel("Menu bar list"))
        popoverSortPopup.addItems(withTitles: Self.popoverSortChoices.map(\.title))
        popoverSortPopup.target = self
        popoverSortPopup.action = #selector(popoverSortChanged)
        notes.addArrangedSubview(row([fixedLabel("Sort notes by", 100), popoverSortPopup]))
        refreshPopoverSortControl()

        // Note editor font
        notes.addArrangedSubview(sectionLabel("Note editor font"))
        editorFontLabel.font = Theme.body(12)
        editorFontLabel.textColor = Theme.textSecondary
        editorFontLabel.lineBreakMode = .byTruncatingMiddle
        updateEditorFontLabel()
        let selectFontBtn = NSButton(title: "Select Font\u{2026}", target: self, action: #selector(selectFont))
        selectFontBtn.bezelStyle = .rounded
        let resetFontBtn = NSButton(title: "Reset", target: self, action: #selector(resetFont))
        resetFontBtn.bezelStyle = .rounded
        notes.addArrangedSubview(row([editorFontLabel, selectFontBtn, resetFontBtn]))

        notes.addArrangedSubview(sectionLabel("Note windows"))
        alwaysOnTopCheckbox.state = PreferencesManager.shared.noteAlwaysOnTop ? .on : .off
        alwaysOnTopCheckbox.target = self
        alwaysOnTopCheckbox.action = #selector(alwaysOnTopToggled)
        notes.addArrangedSubview(alwaysOnTopCheckbox)

        notes.addArrangedSubview(sectionLabel("Open With actions"))
        let owScroll = NSScrollView()
        owScroll.translatesAutoresizingMaskIntoConstraints = false
        owScroll.hasVerticalScroller = true
        owScroll.borderType = .bezelBorder
        // Breathing room so the first row isn't pressed against the box's top edge.
        owScroll.automaticallyAdjustsContentInsets = false
        owScroll.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        owScroll.documentView = openWithTable
        owScroll.heightAnchor.constraint(equalToConstant: 100).isActive = true
        owScroll.widthAnchor.constraint(equalToConstant: 470).isActive = true
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ow"))
        openWithTable.addTableColumn(col)
        openWithTable.headerView = nil
        openWithTable.rowHeight = 22
        openWithTable.delegate = self
        openWithTable.dataSource = self
        notes.addArrangedSubview(owScroll)
        let addOWBtn = NSButton(title: "Add\u{2026}", target: self, action: #selector(addOpenWith))
        addOWBtn.bezelStyle = .rounded
        let editOWBtn = NSButton(title: "Edit\u{2026}", target: self, action: #selector(editOpenWith))
        editOWBtn.bezelStyle = .rounded
        let deleteOWBtn = NSButton(title: "Delete", target: self, action: #selector(deleteOpenWith))
        deleteOWBtn.bezelStyle = .rounded
        notes.addArrangedSubview(row([addOWBtn, editOWBtn, deleteOWBtn]))

        // Capture: hotkeys, the review toast, auto-intel
        let capture = stacks[.capture]!
        capture.addArrangedSubview(sectionLabel("Hotkeys (restart to apply)"))
        quickRecorder.translatesAutoresizingMaskIntoConstraints = false
        detailedRecorder.translatesAutoresizingMaskIntoConstraints = false
        quickRecorder.widthAnchor.constraint(equalToConstant: 180).isActive = true
        quickRecorder.heightAnchor.constraint(equalToConstant: 24).isActive = true
        detailedRecorder.widthAnchor.constraint(equalToConstant: 180).isActive = true
        detailedRecorder.heightAnchor.constraint(equalToConstant: 24).isActive = true
        quickRecorder.keyBinding = PreferencesManager.shared.quickCaptureKey
        detailedRecorder.keyBinding = PreferencesManager.shared.detailedCaptureKey
        quickRecorder.onChanged = { PreferencesManager.shared.quickCaptureKey = $0 }
        detailedRecorder.onChanged = { PreferencesManager.shared.detailedCaptureKey = $0 }
        capture.addArrangedSubview(row([fixedLabel("Quick Capture:", 140), quickRecorder]))
        capture.addArrangedSubview(row([fixedLabel("Detailed Capture:", 140), detailedRecorder]))

        // Toast timeout
        capture.addArrangedSubview(sectionLabel("Review toast timeout (seconds)"))
        timeoutField.stringValue = String(Int(PreferencesManager.shared.toastTimeout))
        timeoutField.translatesAutoresizingMaskIntoConstraints = false
        timeoutField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        timeoutField.target = self
        timeoutField.action = #selector(timeoutChanged)
        capture.addArrangedSubview(timeoutField)

        capture.addArrangedSubview(sectionLabel("Organizing"))
        autoIntelCheckbox.state = PreferencesManager.shared.autoIntelEnabled ? .on : .off
        autoIntelCheckbox.target = self
        autoIntelCheckbox.action = #selector(autoIntelToggled)
        capture.addArrangedSubview(autoIntelCheckbox)

        addSyncSection(to: stacks[.sync]!)
    }

    /// A pane's view: a themed surface holding a scroll view whose flipped document view stacks
    /// sections from the top. Returns the view and the stack to add sections to.
    private func makePaneView() -> (NSView, NSStackView) {
        let content = ThemedSurfaceView(frame: NSRect(origin: .zero, size: PreferencesWindowController.contentSize))

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = Theme.surface
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])

        // FlippedView (from PopoverController) gives top-left origin, so the sections stack down
        // from the top instead of AppKit's default bottom-up document coordinates.
        let documentView = FlippedView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = documentView
        NSLayoutConstraint.activate([
            documentView.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
        ])

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -20),
            // Drives the document view's height, which is what makes the scroll view scroll.
            stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -20),
        ])
        return (content, stack)
    }

    // MARK: - Sync section

    /// Storage modes in popup order, with their titles.
    static let storageModeChoices: [(mode: StorageMode, title: String)] = [
        (.local, "Local folder only"),
        (.s3, "S3 only"),
        (.both, "Local folder + S3"),
    ]

    /// Interval popup choices; the stored value is seconds.
    static let syncIntervalChoices: [(title: String, seconds: TimeInterval)] = [
        ("1 minute", 60), ("5 minutes", 300), ("15 minutes", 900), ("30 minutes", 1800), ("1 hour", 3600),
    ]

    /// Index of the choice closest to `seconds`, so an odd stored value still shows something sensible.
    static func syncIntervalIndex(for seconds: TimeInterval) -> Int {
        let distances = syncIntervalChoices.map { abs($0.seconds - seconds) }
        return distances.firstIndex(of: distances.min() ?? 0) ?? 0
    }

    /// S3 connection and trigger controls apply to every mode but Local.
    static func s3ControlsEnabled(for mode: StorageMode) -> Bool { mode != .local }

    /// The Store Folder chooser is moot in S3 only mode, where the hidden cache is the root.
    static func storeFolderEnabled(for mode: StorageMode) -> Bool { mode != .s3 }

    /// The sync status line: the error, "Syncing\u{2026}", the last sync time, or "Not synced yet".
    static func syncStatusText(status: SyncStatus, lastSync: Date?) -> String {
        switch status {
        case .syncing: return "Syncing\u{2026}"
        case .error(let message): return message
        case .idle:
            guard let lastSync else { return "Not synced yet" }
            let formatter = DateFormatter()
            formatter.dateStyle = Calendar.current.isDateInToday(lastSync) ? .none : .short
            formatter.timeStyle = .short
            return "Last synced \(formatter.string(from: lastSync))"
        }
    }

    /// Builds the Storage & Sync pane: status and Sync Now first, then where notes live
    /// (storage mode, store folder, settings sync), then the S3 connection, then sync triggers.
    private func addSyncSection(to stack: NSStackView) {
        let prefs = PreferencesManager.shared

        stack.addArrangedSubview(sectionLabel("Status"))
        syncStatusLabel.font = Theme.body(12)
        syncStatusLabel.textColor = Theme.textSecondary
        // Shares the row with Sync Now, so it wraps short of the button.
        syncStatusLabel.preferredMaxLayoutWidth = 360
        syncNowButton.bezelStyle = .rounded
        syncNowButton.target = self
        syncNowButton.action = #selector(syncNowPressed)
        stack.addArrangedSubview(row([syncNowButton, syncStatusLabel]))

        stack.addArrangedSubview(sectionLabel("Storage"))
        storageModePopup.addItems(withTitles: Self.storageModeChoices.map(\.title))
        storageModePopup.selectItem(at: Self.storageModeChoices.firstIndex { $0.mode == prefs.storageMode } ?? 0)
        storageModePopup.target = self
        storageModePopup.action = #selector(storageModeChanged)
        stack.addArrangedSubview(row([fixedLabel("Storage", 90), storageModePopup]))

        storePathLabel.stringValue = prefs.storeURL?.path ?? "(not set)"
        storePathLabel.font = Theme.body(12)
        storePathLabel.textColor = Theme.textSecondary
        storePathLabel.lineBreakMode = .byTruncatingMiddle
        storePathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        chooseStoreButton.target = self
        chooseStoreButton.action = #selector(chooseStore)
        chooseStoreButton.bezelStyle = .rounded
        stack.addArrangedSubview(row([fixedLabel("Folder", 90), storePathLabel, chooseStoreButton]))
        storeNoteLabel.font = Theme.body(11.5)
        storeNoteLabel.textColor = Theme.textSecondary
        storeNoteLabel.stringValue = "Not used in S3 only mode: notes live in a hidden cache folder instead."
        stack.addArrangedSubview(storeNoteLabel)

        syncSettingsCheckbox.state = prefs.syncSettingsEnabled ? .on : .off
        syncSettingsCheckbox.target = self
        syncSettingsCheckbox.action = #selector(syncSettingsToggled)
        stack.addArrangedSubview(syncSettingsCheckbox)

        stack.addArrangedSubview(sectionLabel("S3 connection"))
        let fields: [(String, NSTextField, String, String)] = [
            ("Endpoint", endpointField, "https://s3.example.com", prefs.s3Endpoint),
            ("Region", regionField, "us-east-1 (default)", prefs.s3Region),
            ("Bucket", bucketField, "my-notes", prefs.s3Bucket),
            ("Prefix", prefixField, "optional folder, e.g. notes/", prefs.s3Prefix),
            ("Access key ID", accessKeyField, "", prefs.s3AccessKeyID),
        ]
        for (title, field, placeholder, value) in fields {
            configure(field, placeholder: placeholder, value: value)
            stack.addArrangedSubview(row([fixedLabel(title, 90), field]))
        }
        configure(secretField, placeholder: "", value: "")
        refreshSecretPlaceholder()
        stack.addArrangedSubview(row([fixedLabel("Secret key", 90), secretField]))

        pathStyleCheckbox.state = prefs.s3UsePathStyle ? .on : .off
        pathStyleCheckbox.action = #selector(pathStyleToggled)
        stack.addArrangedSubview(pathStyleCheckbox)

        testConnectionButton.bezelStyle = .rounded
        testConnectionButton.target = self
        testConnectionButton.action = #selector(testConnection)
        stack.addArrangedSubview(testConnectionButton)
        testResultLabel.font = Theme.body(12)
        testResultLabel.isHidden = true
        testResultLabel.preferredMaxLayoutWidth = 470
        stack.addArrangedSubview(testResultLabel)

        stack.addArrangedSubview(sectionLabel("Sync triggers"))
        syncOnChangeCheckbox.state = prefs.syncOnChange ? .on : .off
        syncOnChangeCheckbox.action = #selector(syncTriggerToggled)
        syncAtLaunchCheckbox.state = prefs.syncAtLaunch ? .on : .off
        syncAtLaunchCheckbox.action = #selector(syncTriggerToggled)
        syncOnIntervalCheckbox.state = prefs.syncOnInterval ? .on : .off
        syncOnIntervalCheckbox.action = #selector(syncTriggerToggled)
        for checkbox in [syncOnChangeCheckbox, syncAtLaunchCheckbox, syncOnIntervalCheckbox, pathStyleCheckbox] {
            checkbox.font = Theme.body(12.5)
            checkbox.target = self
        }
        stack.addArrangedSubview(syncOnChangeCheckbox)
        stack.addArrangedSubview(syncAtLaunchCheckbox)
        syncIntervalPopup.addItems(withTitles: Self.syncIntervalChoices.map(\.title))
        syncIntervalPopup.selectItem(at: Self.syncIntervalIndex(for: prefs.syncInterval))
        syncIntervalPopup.target = self
        syncIntervalPopup.action = #selector(syncIntervalChanged)
        stack.addArrangedSubview(row([syncOnIntervalCheckbox, syncIntervalPopup]))

        s3Controls = [endpointField, regionField, bucketField, prefixField, accessKeyField, secretField,
                      pathStyleCheckbox, testConnectionButton, syncOnChangeCheckbox, syncAtLaunchCheckbox,
                      syncOnIntervalCheckbox, syncIntervalPopup, syncNowButton]
        applySyncEnablement()
        refreshSyncStatus()
        syncStatusObserver = NotificationCenter.default.addObserver(
            forName: .syncStatusDidChange, object: nil, queue: .main
        ) { [weak self] _ in self?.refreshSyncStatus() }
    }

    deinit {
        if let syncStatusObserver { NotificationCenter.default.removeObserver(syncStatusObserver) }
    }

    /// Common setup for a sync text field: committed on Return or focus loss, never per keystroke.
    private func configure(_ field: NSTextField, placeholder: String, value: String) {
        field.placeholderString = placeholder
        field.stringValue = value
        field.font = Theme.body(12.5)
        field.delegate = self
        field.target = self
        field.action = #selector(syncFieldCommitted)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 340).isActive = true
    }

    /// Enables or disables S3 controls and the Store Folder chooser for the current mode.
    private func applySyncEnablement() {
        let mode = PreferencesManager.shared.storageMode
        let s3On = Self.s3ControlsEnabled(for: mode)
        s3Controls.forEach { $0.isEnabled = s3On }
        syncIntervalPopup.isEnabled = s3On && syncOnIntervalCheckbox.state == .on
        chooseStoreButton.isEnabled = Self.storeFolderEnabled(for: mode)
        storeNoteLabel.isHidden = Self.storeFolderEnabled(for: mode)
    }

    /// Shows "saved" as the secret field's placeholder when a Keychain entry exists.
    private func refreshSecretPlaceholder() {
        do {
            let hasSecret = (try PreferencesManager.shared.s3SecretKey())?.isEmpty == false
            secretField.placeholderString = hasSecret ? "saved" : "not set"
        } catch {
            secretField.placeholderString = "not set"
            showTestResult("Could not read the Keychain: \(error.localizedDescription)", ok: false)
        }
    }

    /// Updates the status line from the engine's current state.
    private func refreshSyncStatus() {
        let engine = SyncEngine.shared
        syncStatusLabel.stringValue = Self.syncStatusText(status: engine.status, lastSync: engine.lastSyncDate)
        if case .error = engine.status {
            syncStatusLabel.textColor = Theme.danger
        } else {
            syncStatusLabel.textColor = Theme.textSecondary
        }
    }

    /// Shows an inline result under Test Connection: green on success, red on failure.
    private func showTestResult(_ text: String, ok: Bool) {
        testResultLabel.stringValue = text
        testResultLabel.textColor = ok ? Theme.accentBorder : Theme.danger
        testResultLabel.isHidden = false
    }

    /// Writes every changed text field to Preferences. Skips unchanged values because each
    /// setter posts `.syncConfigDidChange`, and saves a newly typed secret to the Keychain.
    private func commitSyncFields() {
        let prefs = PreferencesManager.shared
        if endpointField.stringValue != prefs.s3Endpoint { prefs.s3Endpoint = endpointField.stringValue }
        if regionField.stringValue != prefs.s3Region { prefs.s3Region = regionField.stringValue }
        if bucketField.stringValue != prefs.s3Bucket { prefs.s3Bucket = bucketField.stringValue }
        if prefixField.stringValue != prefs.s3Prefix { prefs.s3Prefix = prefixField.stringValue }
        if accessKeyField.stringValue != prefs.s3AccessKeyID { prefs.s3AccessKeyID = accessKeyField.stringValue }
        let secret = secretField.stringValue
        if !secret.isEmpty {
            do {
                try prefs.setS3SecretKey(secret)
                secretField.stringValue = ""
                refreshSecretPlaceholder()
            } catch {
                showTestResult("Could not save the secret key to the Keychain: \(error.localizedDescription)", ok: false)
            }
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitSyncFields()
    }

    // MARK: - Layout helpers

    /// Small-caps section header, matching the design's "HOTKEYS"-style subsection labels.
    private func sectionLabel(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text.uppercased())
        l.font = Theme.body(10.5, weight: .semibold)
        l.textColor = Theme.accentBorder
        return l
    }

    private func fixedLabel(_ text: String, _ width: CGFloat) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = Theme.body(13)
        l.textColor = Theme.textPrimary
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: width).isActive = true
        return l
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = 8
        return s
    }

    /// The status line under the version, e.g. "Last checked 8:27 AM" or "Never checked".
    static func lastCheckedText(_ date: Date?) -> String {
        guard let date = date else { return "Never checked" }
        let formatter = DateFormatter()
        formatter.dateStyle = Calendar.current.isDateInToday(date) ? .none : .short
        formatter.timeStyle = .short
        return "Last checked \(formatter.string(from: date))"
    }

    /// `themeToggle`'s segment order is Dark/Light/System; map the stored preference onto it.
    private func themeToggleIndex(for mode: ThemeMode) -> Int {
        switch mode {
        case .dark: return 0
        case .light: return 1
        case .system: return 2
        }
    }

    private func selectUpdateInterval() {
        let hours = PreferencesManager.shared.updateCheckIntervalHours
        let index = UpdateService.intervalChoices.firstIndex { $0.hours == hours } ?? 2
        updateIntervalPopup.selectItem(at: index)
    }

    private func selectClickBehavior() {
        switch PreferencesManager.shared.clickBehavior {
        case .renderMarkdown: clickBehaviorPopup.selectItem(at: 0)
        case .editRaw: clickBehaviorPopup.selectItem(at: 1)
        case .openCommand: clickBehaviorPopup.selectItem(at: 2)
        }
    }

    private func selectNoteEditMode() {
        switch PreferencesManager.shared.noteEditMode {
        case .doubleClick: noteEditModePopup.selectItem(at: 0)
        case .singleClick: noteEditModePopup.selectItem(at: 1)
        case .alwaysEdit: noteEditModePopup.selectItem(at: 2)
        }
    }

    // MARK: - Sync actions

    @objc private func syncFieldCommitted() { commitSyncFields() }

    @objc private func storageModeChanged() {
        let index = storageModePopup.indexOfSelectedItem
        guard Self.storageModeChoices.indices.contains(index) else { return }
        commitSyncFields()
        // AppDelegate re-applies the store root when it hears the config change.
        PreferencesManager.shared.storageMode = Self.storageModeChoices[index].mode
        applySyncEnablement()
    }

    @objc private func pathStyleToggled() {
        PreferencesManager.shared.s3UsePathStyle = pathStyleCheckbox.state == .on
    }

    @objc private func syncTriggerToggled() {
        let prefs = PreferencesManager.shared
        prefs.syncOnChange = syncOnChangeCheckbox.state == .on
        prefs.syncAtLaunch = syncAtLaunchCheckbox.state == .on
        prefs.syncOnInterval = syncOnIntervalCheckbox.state == .on
        applySyncEnablement()
    }

    @objc private func syncIntervalChanged() {
        let index = syncIntervalPopup.indexOfSelectedItem
        guard Self.syncIntervalChoices.indices.contains(index) else { return }
        PreferencesManager.shared.syncInterval = Self.syncIntervalChoices[index].seconds
    }

    @objc private func syncNowPressed() {
        commitSyncFields()
        SyncEngine.shared.syncNow()
    }

    /// Tests the connection with the fields as currently typed (saved or not) and the typed
    /// secret, falling back to the stored one.
    @objc private func testConnection() {
        commitSyncFields()
        guard let config = PreferencesManager.makeS3Config(
            endpoint: endpointField.stringValue, region: regionField.stringValue,
            bucket: bucketField.stringValue, prefix: prefixField.stringValue,
            usePathStyle: pathStyleCheckbox.state == .on, accessKeyID: accessKeyField.stringValue
        ) else {
            showTestResult("Enter a valid http(s) endpoint, bucket, and access key ID first.", ok: false)
            return
        }
        let secret: String
        do {
            guard let stored = try PreferencesManager.shared.s3SecretKey(), !stored.isEmpty else {
                showTestResult("Enter the secret key first.", ok: false)
                return
            }
            secret = stored
        } catch {
            showTestResult("Could not read the secret key from the Keychain: \(error.localizedDescription)", ok: false)
            return
        }
        testConnectionButton.isEnabled = false
        showTestResult("Testing\u{2026}", ok: true)
        Task { @MainActor in
            defer { testConnectionButton.isEnabled = Self.s3ControlsEnabled(for: PreferencesManager.shared.storageMode) }
            do {
                try await S3Client(config: config, secretKey: secret).testConnection()
                showTestResult("Connected. The bucket is reachable.", ok: true)
            } catch {
                showTestResult(error.localizedDescription, ok: false)
            }
        }
    }

    // MARK: - Actions

    @objc private func chooseStore() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = PreferencesManager.shared.storeURL ?? PreferencesManager.shared.defaultStoreURL
        if panel.runModal() == .OK, let url = panel.url {
            PreferencesManager.shared.storeURL = url
            storePathLabel.stringValue = url.path
            // Switches the root (unless S3-only mode keeps it on the cache), restarts the
            // watcher and settings mirror, and reloads the UI.
            (NSApp.delegate as? AppDelegate)?.applyStoreRoot()
        }
    }

    @objc private func clickBehaviorChanged() {
        switch clickBehaviorPopup.indexOfSelectedItem {
        case 0: PreferencesManager.shared.clickBehavior = .renderMarkdown
        case 1: PreferencesManager.shared.clickBehavior = .editRaw
        default: PreferencesManager.shared.clickBehavior = .openCommand
        }
    }

    /// Cmd+Q choices in popup order.
    static let cmdQChoices: [(action: CmdQAction, title: String)] = [
        (.quit, "Quit ThoughtQueue"), (.closeNote, "Close the front window"), (.nothing, "Do nothing"),
    ]

    /// Show the stored Cmd+Q settings; the confirmation only applies to quitting.
    private func refreshCmdQControls() {
        let prefs = PreferencesManager.shared
        cmdQPopup.selectItem(at: Self.cmdQChoices.firstIndex { $0.action == prefs.cmdQAction } ?? 0)
        confirmQuitCheckbox.state = prefs.confirmQuit ? .on : .off
        confirmQuitCheckbox.isEnabled = prefs.cmdQAction == .quit
    }

    @objc private func cmdQActionChanged() {
        let index = cmdQPopup.indexOfSelectedItem
        guard Self.cmdQChoices.indices.contains(index) else { return }
        PreferencesManager.shared.cmdQAction = Self.cmdQChoices[index].action
        refreshCmdQControls()
    }

    /// Popover sort choices in popup order.
    static let popoverSortChoices: [(sort: PopoverSort, title: String)] = [
        (.lastEdited, "Last edited"), (.category, "Category"),
    ]

    /// Show the stored popover sort.
    private func refreshPopoverSortControl() {
        let current = PreferencesManager.shared.popoverSort
        popoverSortPopup.selectItem(at: Self.popoverSortChoices.firstIndex { $0.sort == current } ?? 0)
    }

    @objc private func popoverSortChanged() {
        let index = popoverSortPopup.indexOfSelectedItem
        guard Self.popoverSortChoices.indices.contains(index) else { return }
        PreferencesManager.shared.popoverSort = Self.popoverSortChoices[index].sort
    }

    @objc private func confirmQuitToggled(_ sender: NSButton) {
        PreferencesManager.shared.confirmQuit = sender.state == .on
    }

    @objc private func noteEditModeChanged() {
        switch noteEditModePopup.indexOfSelectedItem {
        case 0: PreferencesManager.shared.noteEditMode = .doubleClick
        case 1: PreferencesManager.shared.noteEditMode = .singleClick
        default: PreferencesManager.shared.noteEditMode = .alwaysEdit
        }
    }

    @objc private func timeoutChanged() {
        if let v = Double(timeoutField.stringValue), v > 0 {
            PreferencesManager.shared.toastTimeout = v
        }
    }

    // MARK: - Themes

    /// Refill both theme popups from `ThemeLibrary`, select the stored choices, and show any
    /// custom files that failed to load.
    private func refreshThemeControls() {
        let library = ThemeLibrary.shared
        let prefs = PreferencesManager.shared
        fillThemePopup(lightThemePopup, themes: library.themes(for: .light),
                       selected: library.resolve(id: prefs.lightThemeID, appearance: .light).id)
        fillThemePopup(darkThemePopup, themes: library.themes(for: .dark),
                       selected: library.resolve(id: prefs.darkThemeID, appearance: .dark).id)
        let failures = library.failures.map { "\($0.fileName): \($0.reason)" }
        themeFailuresLabel.stringValue = failures.joined(separator: "\n")
        themeFailuresLabel.isHidden = failures.isEmpty
    }

    /// Each item carries its theme id as `representedObject`; custom themes are marked.
    private func fillThemePopup(_ popup: NSPopUpButton, themes: [ThemePalette], selected: String) {
        popup.removeAllItems()
        for theme in themes {
            popup.addItem(withTitle: theme.isBuiltIn ? theme.name : "\(theme.name) (custom)")
            popup.lastItem?.representedObject = theme.id
        }
        if let index = themes.firstIndex(where: { $0.id == selected }) { popup.selectItem(at: index) }
    }

    @objc private func lightThemeChanged(_ sender: NSPopUpButton) {
        PreferencesManager.shared.lightThemeID = sender.selectedItem?.representedObject as? String
    }

    @objc private func darkThemeChanged(_ sender: NSPopUpButton) {
        PreferencesManager.shared.darkThemeID = sender.selectedItem?.representedObject as? String
    }

    /// Pick a theme JSON file, copy it into the Themes folder, and switch to it for its appearance.
    @objc private func importTheme() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let theme = try ThemeLibrary.shared.importTheme(from: url)
            switch theme.appearance {
            case .light: PreferencesManager.shared.lightThemeID = theme.id
            case .dark: PreferencesManager.shared.darkThemeID = theme.id
            }
            refreshThemeControls()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't import theme"
            alert.informativeText = "\(error)"
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    @objc private func openThemesFolder() {
        do {
            NSWorkspace.shared.open(try ThemeLibrary.shared.ensureFolder())
        } catch {
            themeFailuresLabel.stringValue = "Couldn't create the Themes folder: \(error.localizedDescription)"
            themeFailuresLabel.isHidden = false
        }
    }

    /// Re-read the Themes folder after the user edits a file by hand, and re-apply.
    @objc private func reloadThemes() {
        ThemeLibrary.shared.reload()
        ThemeLibrary.shared.apply()
        refreshThemeControls()
    }

    // MARK: - Interface font

    /// Fill the family and size popups and select whatever is currently stored.
    private func setupUIFontControls() {
        uiFontFamilyChoices = [nil, Theme.systemFamily] + NSFontManager.shared.availableFontFamilies.sorted()
        uiFontPopup.addItems(withTitles: ["Figtree (bundled)", "System"]
            + NSFontManager.shared.availableFontFamilies.sorted())
        let currentFamily = PreferencesManager.shared.uiFontFamily
        uiFontPopup.selectItem(at: uiFontFamilyChoices.firstIndex(where: { $0 == currentFamily }) ?? 0)
        uiFontPopup.target = self
        uiFontPopup.action = #selector(uiFontFamilyChanged)

        uiFontSizePopup.addItems(withTitles: PreferencesManager.uiFontScaleChoices.map(\.title))
        let currentScale = PreferencesManager.shared.uiFontScale
        let scaleIndex = PreferencesManager.uiFontScaleChoices.firstIndex { abs($0.scale - currentScale) < 0.001 }
        uiFontSizePopup.selectItem(at: scaleIndex ?? 1)
        uiFontSizePopup.target = self
        uiFontSizePopup.action = #selector(uiFontSizeChanged)
    }

    @objc private func uiFontFamilyChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard index >= 0, index < uiFontFamilyChoices.count else { return }
        PreferencesManager.shared.uiFontFamily = uiFontFamilyChoices[index]
    }

    @objc private func uiFontSizeChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard index >= 0, index < PreferencesManager.uiFontScaleChoices.count else { return }
        PreferencesManager.shared.uiFontScale = PreferencesManager.uiFontScaleChoices[index].scale
    }

    // MARK: - Editor font

    private func updateEditorFontLabel() {
        let font = PreferencesManager.shared.editorFont
        editorFontLabel.stringValue = "\(font.displayName ?? font.fontName), \(Int(font.pointSize)) pt"
    }

    /// Open the system font panel seeded with the current editor font.
    @objc private func selectFont() {
        let fm = NSFontManager.shared
        fm.target = self
        fm.action = #selector(changeFont(_:))
        fm.setSelectedFont(PreferencesManager.shared.editorFont, isMultiple: false)
        fm.orderFrontFontPanel(self)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Font panel callback: convert the current font through the panel and persist it.
    @objc func changeFont(_ sender: NSFontManager?) {
        guard let fm = sender else { return }
        let newFont = fm.convert(PreferencesManager.shared.editorFont)
        PreferencesManager.shared.editorFont = newFont
        updateEditorFontLabel()
    }

    @objc private func resetFont() {
        PreferencesManager.shared.editorFont = .systemFont(ofSize: PreferencesManager.defaultEditorFontSize)
        updateEditorFontLabel()
    }

    @objc private func autoIntelToggled(_ sender: NSButton) {
        PreferencesManager.shared.autoIntelEnabled = sender.state == .on
    }

    @objc private func startAtLoginToggled(_ sender: NSButton) {
        PreferencesManager.shared.startAtLogin = sender.state == .on
    }

    @objc private func alwaysOnTopToggled(_ sender: NSButton) {
        PreferencesManager.shared.noteAlwaysOnTop = sender.state == .on
    }

    @objc private func syncSettingsToggled(_ sender: NSButton) {
        PreferencesManager.shared.syncSettingsEnabled = sender.state == .on
        SettingsSync.shared.syncEnabledChanged()
    }

    @objc private func autoUpdateToggled(_ sender: NSButton) {
        PreferencesManager.shared.autoUpdateCheckEnabled = sender.state == .on
        updateIntervalPopup.isEnabled = sender.state == .on
    }

    @objc private func updateIntervalChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        guard index >= 0, index < UpdateService.intervalChoices.count else { return }
        PreferencesManager.shared.updateCheckIntervalHours = UpdateService.intervalChoices[index].hours
    }

    /// The update prompt itself is shown by `UpdateService`; this only reports the outcome
    /// inline so a "you're up to date" result doesn't need a second dialog to dismiss.
    @objc private func checkNow() {
        checkNowButton.isEnabled = false
        updateStatusLabel.stringValue = "Checking\u{2026}"
        UpdateService.shared.check(userInitiated: true) { [weak self] result in
            guard let self = self else { return }
            self.checkNowButton.isEnabled = true
            switch result {
            case .success(let release?):
                self.updateStatusLabel.stringValue = "Update available: \(release.version)"
            case .success(nil):
                self.updateStatusLabel.stringValue = "Up to date. "
                    + Self.lastCheckedText(PreferencesManager.shared.lastUpdateCheckAt)
            case .failure(let error as UpdateService.UpdateError) where error == .localDevelopmentBuild:
                self.updateStatusLabel.stringValue = error.localizedDescription
                    ?? "Local development build"
                self.checkNowButton.isEnabled = false
            case .failure(let error):
                self.updateStatusLabel.stringValue = "Check failed: \(error.localizedDescription)"
            }
        }
    }

    @objc private func addOpenWith() {
        presentOpenWithEditor(existing: nil)
    }

    @objc private func editOpenWith() {
        let row = openWithTable.selectedRow
        guard row >= 0, row < openWithActions.count else {
            ToastWindow.show(message: "Select an action to edit")
            return
        }
        presentOpenWithEditor(existing: row)
    }

    @objc private func deleteOpenWith() {
        let row = openWithTable.selectedRow
        guard row >= 0, row < openWithActions.count else {
            ToastWindow.show(message: "Select an action to delete")
            return
        }
        openWithActions.remove(at: row)
        PreferencesManager.shared.openWithActions = openWithActions
        openWithTable.reloadData()
    }

    /// Modal editor for an open-with action. `existing` is the row index to edit, or nil to add.
    /// Persists via the Codable model (rule #11).
    private func presentOpenWithEditor(existing: Int?) {
        let editing = existing.map { openWithActions[$0] }

        let alert = NSAlert()
        alert.messageText = existing == nil ? "Add Open With Action" : "Edit Open With Action"
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let width: CGFloat = 440
        let fieldX: CGFloat = 95
        let browseW: CGFloat = 86
        let fieldW = width - fieldX - browseW - 8
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 130))

        let nameField = NSTextField(frame: NSRect(x: fieldX, y: 102, width: width - fieldX, height: 24))
        nameField.placeholderString = "Name (e.g. Zed)"
        nameField.stringValue = editing?.name ?? ""
        accessory.addSubview(label("Name:", y: 104))
        accessory.addSubview(nameField)

        // "Method" describes how THIS destination delivers a note; it is a property of the
        // destination, not of any note. Picking a method swaps the row below in place.
        let typePopup = NSPopUpButton(frame: NSRect(x: fieldX, y: 70, width: 200, height: 24))
        typePopup.addItems(withTitles: ["Run a command", "Send to an app"])
        typePopup.selectItem(at: (editing?.type ?? .command) == .appInput ? 1 : 0)
        accessory.addSubview(label("Method:", y: 72))
        accessory.addSubview(typePopup)

        // Command and App share the same row; only one is shown for the selected method.
        let commandLabel = label("Command:", y: 40)
        let templateField = NSTextField(frame: NSRect(x: fieldX, y: 38, width: fieldW, height: 24))
        templateField.placeholderString = "Command, e.g. zed {path}"
        templateField.stringValue = editing?.commandTemplate ?? ""
        accessory.addSubview(commandLabel)
        accessory.addSubview(templateField)

        let appLabel = label("App:", y: 40)
        let bundleField = NSTextField(frame: NSRect(x: fieldX, y: 38, width: fieldW, height: 24))
        bundleField.placeholderString = "App bundle id"
        bundleField.stringValue = editing?.appBundleId ?? ""
        accessory.addSubview(appLabel)
        accessory.addSubview(bundleField)

        let inputLabel = label("Input:", y: 8)
        let modePopup = NSPopUpButton(frame: NSRect(x: fieldX, y: 6, width: 200, height: 24))
        modePopup.addItems(withTitles: ["File reference (@path)", "Paste contents"])
        modePopup.selectItem(at: (editing?.inputMode ?? .reference) == .body ? 1 : 0)
        accessory.addSubview(inputLabel)
        accessory.addSubview(modePopup)

        // Browse for a command: pick an executable or .app and build the command template.
        let browseCommand = ActionTrampoline {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.treatsFilePackagesAsDirectories = false
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            templateField.stringValue = OpenWithService.commandTemplate(forChosenURL: url)
            if nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                nameField.stringValue = url.deletingPathExtension().lastPathComponent
            }
        }
        let browseCommandBtn = NSButton(title: "Browse\u{2026}", target: browseCommand, action: #selector(ActionTrampoline.fire))
        browseCommandBtn.bezelStyle = .rounded
        browseCommandBtn.frame = NSRect(x: width - browseW, y: 37, width: browseW, height: 26)
        accessory.addSubview(browseCommandBtn)

        // Browse for an app: pick a .app and derive its bundle id automatically.
        let chooseApp = ActionTrampoline {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            if let bundleId = Bundle(url: url)?.bundleIdentifier {
                bundleField.stringValue = bundleId
            }
            if nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                nameField.stringValue = url.deletingPathExtension().lastPathComponent
            }
        }
        let chooseAppBtn = NSButton(title: "Choose App\u{2026}", target: chooseApp, action: #selector(ActionTrampoline.fire))
        chooseAppBtn.bezelStyle = .rounded
        chooseAppBtn.frame = NSRect(x: width - browseW, y: 37, width: browseW, height: 26)
        accessory.addSubview(chooseAppBtn)

        // Show only the fields relevant to the selected method.
        let commandViews: [NSView] = [commandLabel, templateField, browseCommandBtn]
        let appViews: [NSView] = [appLabel, bundleField, chooseAppBtn, inputLabel, modePopup]
        let applyMethodVisibility = ActionTrampoline {
            let isApp = typePopup.indexOfSelectedItem == 1
            commandViews.forEach { $0.isHidden = isApp }
            appViews.forEach { $0.isHidden = !isApp }
        }
        typePopup.target = applyMethodVisibility
        typePopup.action = #selector(ActionTrampoline.fire)
        applyMethodVisibility.fire() // set initial state

        alert.accessoryView = accessory

        let response: NSApplication.ModalResponse
        if let window = window {
            // Synchronous modal sheet for simplicity.
            response = alert.runModal()
            _ = window
        } else {
            response = alert.runModal()
        }
        // Keep the trampolines alive until the modal closes.
        _ = (browseCommand, chooseApp, applyMethodVisibility)
        guard response == .alertFirstButtonReturn else { return }

        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { ToastWindow.show(message: "Name is required"); return }

        let type: OpenWithType = typePopup.indexOfSelectedItem == 1 ? .appInput : .command
        var action = editing ?? OpenWithAction(name: name, type: type)
        action.name = name
        action.type = type
        if type == .command {
            action.commandTemplate = templateField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            action.appBundleId = nil
            action.inputMode = nil
        } else {
            action.appBundleId = bundleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            action.inputMode = modePopup.indexOfSelectedItem == 1 ? .body : .reference
            action.commandTemplate = nil
        }

        if let row = existing {
            openWithActions[row] = action
        } else {
            openWithActions.append(action)
        }
        PreferencesManager.shared.openWithActions = openWithActions
        openWithTable.reloadData()
    }

    private func label(_ text: String, y: CGFloat) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.frame = NSRect(x: 0, y: y, width: 85, height: 20)
        l.alignment = .right
        l.font = .systemFont(ofSize: 12)
        return l
    }

    // MARK: - Open-with table

    func numberOfRows(in tableView: NSTableView) -> Int { openWithActions.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let a = openWithActions[row]
        let detail: String
        switch a.type {
        case .command: detail = a.commandTemplate ?? ""
        case .appInput: detail = "\(a.appBundleId ?? "") [\(a.inputMode?.rawValue ?? "reference")]"
        }
        let label = NSTextField(labelWithString: "\(a.name) — \(detail)")
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        // Wrap so the label can be vertically centered and inset within the taller row.
        let cell = NSTableCellView()
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

// MARK: - Shortcut Recorder

final class ShortcutRecorderView: NSView {
    var keyBinding: KeyBinding = .defaultQuickCapture { didSet { updateDisplay() } }
    var onChanged: ((KeyBinding) -> Void)?

    private let label = NSTextField(labelWithString: "")
    private var isRecording = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setup() {
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.cornerRadius = 4
        label.font = .systemFont(ofSize: 12)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateDisplay()
    }

    override var wantsUpdateLayer: Bool { true }

    /// Re-resolves the border `cgColor` whenever AppKit needs the layer redrawn, including on an
    /// appearance change (see `ThemedSurfaceView`), instead of the recording-state color going
    /// stale after a theme switch.
    override func updateLayer() {
        layer?.borderColor = (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
    }

    private func updateDisplay() {
        label.stringValue = isRecording ? "Press shortcut\u{2026}" : describe(keyBinding)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isRecording = true
        updateDisplay()
        window?.makeFirstResponder(self)
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { super.keyDown(with: event); return }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard !flags.isEmpty else { return }
        var cgFlags = CGEventFlags()
        if flags.contains(.command) { cgFlags.insert(.maskCommand) }
        if flags.contains(.shift) { cgFlags.insert(.maskShift) }
        if flags.contains(.option) { cgFlags.insert(.maskAlternate) }
        if flags.contains(.control) { cgFlags.insert(.maskControl) }
        let binding = KeyBinding(keyCode: Int64(event.keyCode), modifiers: cgFlags)
        keyBinding = binding
        isRecording = false
        updateDisplay()
        onChanged?(binding)
    }

    private func describe(_ binding: KeyBinding) -> String {
        var parts: [String] = []
        if binding.modifiers.contains(.maskControl) { parts.append("\u{2303}") }
        if binding.modifiers.contains(.maskAlternate) { parts.append("\u{2325}") }
        if binding.modifiers.contains(.maskShift) { parts.append("\u{21E7}") }
        if binding.modifiers.contains(.maskCommand) { parts.append("\u{2318}") }
        parts.append(keyName(UInt16(binding.keyCode)))
        return parts.joined()
    }

    private func keyName(_ keyCode: UInt16) -> String {
        let map: [UInt16: String] = [
            0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G", 0x06: "Z",
            0x07: "X", 0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E",
            0x0F: "R", 0x10: "Y", 0x11: "T", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4",
            0x17: "5", 0x16: "6", 0x1A: "7", 0x1C: "8", 0x19: "9", 0x1D: "0", 0x1F: "O",
            0x20: "U", 0x22: "I", 0x23: "P", 0x25: "L", 0x26: "J", 0x28: "K", 0x2D: "N", 0x2E: "M",
        ]
        return map[keyCode] ?? "?"
    }
}
