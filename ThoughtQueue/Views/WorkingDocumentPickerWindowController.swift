import Cocoa

/// A small searchable list for choosing the working document, shown when the menu bar icon is
/// double-clicked but no working document is set (or its file is gone). Picking a note stores
/// it as the working document and opens it. Return, click, or double-click picks; arrow keys
/// move the selection; Escape cancels.
final class WorkingDocumentPickerWindowController: NSWindowController, NSWindowDelegate,
    NSTableViewDataSource, NSTableViewDelegate {
    /// The one open picker, so a repeated double-click focuses it instead of stacking copies.
    private static var current: WorkingDocumentPickerWindowController?

    /// Opens the chosen note. Swappable so tests can pick without opening windows.
    var opener: (Note) -> Void = { NoteWindowController.show(note: $0) }

    private let allNotes: [Note]
    private(set) var filtered: [Note]
    private let searchField = ThemedSearchField()
    private let tableView = NSTableView()

    /// Show the picker (or focus the open one) over all visible notes. `message` explains why it
    /// appeared, e.g. that the previous working document is missing.
    static func show(message: String) {
        if let current {
            NoteWindowController.focus(current.window)
            current.searchField.focus()
            return
        }
        let picker = WorkingDocumentPickerWindowController(notes: NoteStore.shared.visibleNotes(), message: message)
        current = picker
        NoteWindowController.focus(picker.window)
        picker.window?.center()
        picker.searchField.focus()
    }

    /// Build a picker over `notes` (already in display order, newest first).
    init(notes: [Note], message: String = "Choose a working document") {
        allNotes = notes
        filtered = notes
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 360),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Working Document"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        // Above pinned note windows, below `.floating` overlays (see CLAUDE.md window levels).
        window.level = PreferencesWindowController.level
        super.init(window: window)
        window.delegate = self
        buildContent(message: message)
        selectRow(0)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Lay out the prompt, search field, and note list.
    private func buildContent(message: String) {
        let container = ThemedSurfaceView(frame: NSRect(x: 0, y: 0, width: 380, height: 360))

        let prompt = NSTextField(labelWithString: message)
        prompt.font = Theme.heading(15)
        prompt.textColor = Theme.textPrimary
        prompt.lineBreakMode = .byTruncatingTail
        prompt.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(prompt)

        searchField.placeholderString = "Search notes\u{2026}"
        searchField.onChange = { [weak self] _ in self?.applyFilter() }
        searchField.onCommand = { [weak self] selector in self?.handleCommand(selector) ?? false }
        container.addSubview(searchField)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note"))
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.rowHeight = Theme.metric(30)
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        // Focus stays in the search field so typing and arrow keys always work.
        tableView.refusesFirstResponder = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.doubleAction = #selector(rowClicked)

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        container.addSubview(scrollView)

        NSLayoutConstraint.activate([
            prompt.topAnchor.constraint(equalTo: container.topAnchor, constant: 34),
            prompt.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            prompt.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -14),
            searchField.topAnchor.constraint(equalTo: prompt.bottomAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -6),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
        ])
        window?.contentView = container
    }

    // MARK: - Filtering and selection

    /// Re-rank the list for the current query and select the best match.
    private func applyFilter() {
        filtered = FuzzySearch.rank(notes: allNotes, query: searchField.stringValue)
        tableView.reloadData()
        selectRow(0)
    }

    /// Select `row` if it exists and scroll it into view.
    private func selectRow(_ row: Int) {
        guard filtered.indices.contains(row) else {
            tableView.deselectAll(nil)
            return
        }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    /// Keyboard commands forwarded from the search field. Returns true when handled.
    private func handleCommand(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            selectRow(min(tableView.selectedRow + 1, filtered.count - 1))
            return true
        case #selector(NSResponder.moveUp(_:)):
            selectRow(max(tableView.selectedRow - 1, 0))
            return true
        case #selector(NSResponder.insertNewline(_:)):
            choose(at: tableView.selectedRow)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }

    @objc private func rowClicked() {
        choose(at: tableView.clickedRow)
    }

    /// Make the note at `row` of the filtered list the working document, close the picker, and
    /// open the note. Out-of-range rows (empty list, click below the last row) do nothing.
    func choose(at row: Int) {
        guard filtered.indices.contains(row) else { return }
        let note = filtered[row]
        PreferencesManager.shared.workingDocumentURL = note.url
        close()
        opener(note)
    }

    func windowWillClose(_ notification: Notification) {
        if Self.current === self { Self.current = nil }
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PickerRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let note = filtered[row]
        let title = NSTextField(labelWithString: note.title)
        title.font = Theme.body(13)
        title.textColor = Theme.textPrimary
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let category = NSTextField(labelWithString: note.categoryDisplay)
        category.font = Theme.body(11)
        category.textColor = Theme.textSecondary
        category.lineBreakMode = .byTruncatingTail
        category.setContentHuggingPriority(.required, for: .horizontal)

        let stack = NSStackView(views: [title, category])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        return stack
    }
}

/// Picker row with the theme's selection wash instead of the system's blue highlight.
private final class PickerRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        Theme.accentSelectionBackground.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 0), xRadius: Theme.radiusSmall, yRadius: Theme.radiusSmall).fill()
    }
}
