import Cocoa

/// Left-click popover: a search field over the full notes list with per-row quick actions.
final class PopoverController: NSObject, NSPopoverDelegate {
    private let popover = NSPopover()
    private let viewController = PopoverViewController()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    /// Event timestamp (seconds since boot) of the click that opened the popover.
    private var openedAt: TimeInterval = 0

    /// The menu bar button the popover hangs from. A press on it while the popover is up is
    /// handled here (see `statusClickWhileOpen`), never by the button itself.
    weak var statusButton: NSView?
    /// Called when the press on `statusButton` is the second half of a double-click.
    var onStatusDoubleClick: (() -> Void)?

    /// What a press on the status button does while the popover is showing.
    enum StatusClickWhileOpen: Equatable {
        /// Second click of a double: close the popover and open the working document.
        case workingDocument
        /// A later left click: just close the popover (a toggle).
        case close
        /// Right click: close the popover and let the button show its menu.
        case closeAndPassThrough
    }

    /// Decide what a press on the status button means while the popover is showing. Pure so it is
    /// testable without NSEvents. A press counts as the second half of a double-click if the
    /// window server says so (`clickCount >= 2`) or if it lands within `doubleClickInterval` of
    /// the click that opened the popover, which covers the click count being reset by the
    /// popover taking key status in between.
    static func statusClickWhileOpen(isRightClick: Bool, clickCount: Int,
                                     secondsSinceOpen: TimeInterval,
                                     doubleClickInterval: TimeInterval) -> StatusClickWhileOpen {
        if isRightClick { return .closeAndPassThrough }
        if clickCount >= 2 || (secondsSinceOpen >= 0 && secondsSinceOpen <= doubleClickInterval) {
            return .workingDocument
        }
        return .close
    }

    override init() {
        super.init()
        popover.contentViewController = viewController
        // Not `.transient`: a transient popover dismisses itself on the status button's next
        // mouse-down, which both swallowed the second click of a double-click and made a slow
        // second click close then instantly reopen the popover. Our own monitors below do all of
        // the dismissing instead, so every press on the button is routed deliberately.
        popover.behavior = .applicationDefined
        popover.delegate = self
        popover.contentSize = NSSize(width: 380, height: 440)
        viewController.onRequestClose = { [weak self] in self?.popover.close() }
    }

    func toggle(relativeTo rect: NSRect, of view: NSView) {
        if popover.isShown {
            popover.close()
        } else {
            // A status-item popover otherwise inherits the appearance of the menu bar's own
            // (dark) window rather than the app's chosen theme, leaving it stuck dark regardless
            // of the Light/Dark/System preference. `NSApp.effectiveAppearance` already reflects
            // that preference (`PreferencesManager.applyThemeMode` keeps it in sync), so force
            // the popover to match it explicitly, freshly on every open in case the theme
            // changed since the last time it was shown.
            popover.appearance = NSApp.effectiveAppearance
            // The sort toggle only lasts for one showing; every open starts from the preference.
            viewController.sort = PreferencesManager.shared.popoverSort
            viewController.reload()
            popover.show(relativeTo: rect, of: view, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            openedAt = NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime
            startEventMonitors()
        }
    }

    /// Dismiss the popover if it is showing. No-op otherwise.
    func close() {
        popover.close()
    }

    private func startEventMonitors() {
        if globalMonitor == nil {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.popover.close()
            }
        }
        if localMonitor == nil {
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                self?.handleLocalEvent(event) ?? event
            }
        }
        if resignObserver == nil {
            // A transient popover closed when the app lost focus; keep that behavior.
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.popover.close() }
        }
    }

    /// Route an in-app event while the popover is showing. Returns nil to swallow the event.
    private func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        guard popover.isShown, let popoverWindow = popover.contentViewController?.view.window else { return event }

        if event.type == .keyDown {
            // Escape closes, as it did for the transient popover.
            if event.keyCode == 53, event.window === popoverWindow {
                popover.close()
                return nil
            }
            return event
        }

        if event.window === popoverWindow { return event }

        guard let button = statusButton, event.window === button.window,
              button.bounds.contains(button.convert(event.locationInWindow, from: nil)) else {
            popover.close()
            return event
        }

        let decision = Self.statusClickWhileOpen(
            isRightClick: event.type == .rightMouseDown, clickCount: event.clickCount,
            secondsSinceOpen: event.timestamp - openedAt, doubleClickInterval: NSEvent.doubleClickInterval)
        popover.close()
        switch decision {
        case .workingDocument:
            onStatusDoubleClick?()
            return nil
        case .close:
            // Swallowed so the button's mouse-up action does not reopen the popover.
            return nil
        case .closeAndPassThrough:
            return event
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let g = globalMonitor { NSEvent.removeMonitor(g); globalMonitor = nil }
        if let l = localMonitor { NSEvent.removeMonitor(l); localMonitor = nil }
        if let r = resignObserver { NotificationCenter.default.removeObserver(r); resignObserver = nil }
    }
}

final class PopoverViewController: NSViewController {
    var onRequestClose: (() -> Void)?

    private var searchField: ThemedSearchField!
    private var sortButton: ToggleIconButton!
    private var stackView: NSStackView!
    private var allNotes: [Note] = []
    private var filtered: [Note] = []
    private var reloadWorkItem: DispatchWorkItem?
    /// Fires about once a minute so relative last-updated captions do not sit stale.
    private var updatedRefreshTimer: Timer?

    /// Order of the list while the search field is empty. Reset from the preference on each
    /// open; the header button flips it for the current showing only.
    var sort: PopoverSort = PreferencesManager.shared.popoverSort {
        didSet {
            guard sort != oldValue else { return }
            updateSortButton()
            if isViewLoaded { rebuild() }
        }
    }

    override func loadView() {
        let container = ThemedSurfaceView(frame: NSRect(x: 0, y: 0, width: 380, height: 440))

        let addButton = ThemedButton(title: "+ Add", prominent: true, target: self, action: #selector(addNote))
        container.addSubview(addButton)

        // Secondary styling keeps "+ Add" the primary action; this one starts a checkbox list.
        let listButton = ThemedButton(title: "+ List", prominent: false, target: self, action: #selector(addChecklist))
        container.addSubview(listButton)

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(separator)

        searchField = ThemedSearchField()
        searchField.placeholderString = "Search notes\u{2026}"
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.onChange = { [weak self] _ in self?.applyFilter() }
        container.addSubview(searchField)

        sortButton = ToggleIconButton(title: "", target: self, action: #selector(toggleSort))
        sortButton.bezelStyle = .inline
        sortButton.isBordered = false
        sortButton.imagePosition = .imageOnly
        sortButton.imageScaling = .scaleProportionallyDown
        sortButton.contentTintColor = Theme.iconStroke
        sortButton.wantsLayer = true
        sortButton.layer?.cornerRadius = Theme.radiusSmall
        sortButton.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(sortButton)
        updateSortButton()

        stackView = NSStackView()
        stackView.orientation = .vertical
        stackView.alignment = .width
        stackView.spacing = 4

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let flip = FlippedView()
        flip.translatesAutoresizingMaskIntoConstraints = false
        flip.addSubview(stackView)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: flip.topAnchor, constant: 8),
            stackView.leadingAnchor.constraint(equalTo: flip.leadingAnchor, constant: 8),
            stackView.trailingAnchor.constraint(equalTo: flip.trailingAnchor, constant: -8),
            stackView.bottomAnchor.constraint(equalTo: flip.bottomAnchor, constant: -8),
        ])
        scrollView.documentView = flip
        container.addSubview(scrollView)
        flip.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor).isActive = true

        // Rows scrolling out from under a stationary cursor don't get a mouseExited on their
        // own (AppKit only updates tracking areas on actual mouse movement), which otherwise
        // leaves their hover highlight stuck. Recompute it directly on every scroll tick.
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollViewDidScroll), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: sortButton.leadingAnchor, constant: -6),

            sortButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            sortButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            sortButton.widthAnchor.constraint(equalToConstant: Theme.metric(28)),
            sortButton.heightAnchor.constraint(equalToConstant: Theme.metric(28)),

            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: separator.topAnchor),

            separator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: addButton.topAnchor, constant: -10),

            addButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            addButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            addButton.heightAnchor.constraint(equalToConstant: Theme.metric(32)),

            // Equal halves of the bottom bar. ThemedButton installs its own height constraint.
            listButton.leadingAnchor.constraint(equalTo: addButton.trailingAnchor, constant: 8),
            listButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            listButton.widthAnchor.constraint(equalTo: addButton.widthAnchor),
            listButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
        ])

        self.view = container
        NotificationCenter.default.addObserver(self, selector: #selector(onNotesChanged), name: .notesDidChange, object: nil)
        startUpdatedRefreshTimer()
    }

    deinit {
        updatedRefreshTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    /// Recompute relative captions so they stay current while the popover is open.
    private func startUpdatedRefreshTimer() {
        updatedRefreshTimer?.invalidate()
        updatedRefreshTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.refreshUpdatedLabels()
        }
    }

    /// Update each visible row's last-updated caption from its existing note snapshot.
    private func refreshUpdatedLabels() {
        for case let row as NoteRowView in stackView.arrangedSubviews {
            row.refreshUpdatedLabel()
        }
    }

    @objc private func onNotesChanged() {
        let schedule = { [weak self] in
            self?.reloadWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.reload() }
            self?.reloadWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: item)
        }
        if Thread.isMainThread { schedule() } else { DispatchQueue.main.async { schedule() } }
    }

    func reload() {
        _ = view
        // Archived folders stay on disk and in the navigator; they just leave this dropdown.
        allNotes = NoteStore.shared.visibleNotes()
        applyFilter()
    }

    @objc private func scrollViewDidScroll() {
        for case let row as NoteRowView in stackView.arrangedSubviews {
            row.refreshHoverState()
        }
    }

    private func applyFilter() {
        let query = searchField?.stringValue ?? ""
        filtered = FuzzySearch.rank(notes: allNotes, query: query)
        rebuild()
    }

    private func rebuild() {
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }

        if filtered.isEmpty {
            let empty = NSTextField(labelWithString: allNotes.isEmpty ? "No notes yet." : "No matches.")
            empty.font = Theme.body(13)
            empty.textColor = Theme.textSecondary
            empty.alignment = .center
            stackView.addArrangedSubview(empty)
            return
        }

        let query = (searchField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // A search keeps its fuzzy ranking; grouping only applies to the full, unfiltered list.
        guard query.isEmpty, sort == .category else {
            filtered.forEach { addRow($0, showCategory: true) }
            return
        }
        for group in NoteSorting.grouped(filtered) {
            stackView.addArrangedSubview(groupHeader(group.category))
            // The group header already names the category, so repeating it on each row is noise.
            group.notes.forEach { addRow($0, showCategory: false) }
        }
    }

    /// Append one compact note row to the list.
    private func addRow(_ note: Note, showCategory: Bool) {
        let row = NoteRowView(note: note, compact: true, showCategory: showCategory) { [weak self] in
            self?.onRequestClose?()
        }
        stackView.addArrangedSubview(row)
    }

    /// Small category caption shown above each group when sorting by category.
    private func groupHeader(_ name: String) -> NSView {
        let label = NSTextField(labelWithString: name.uppercased())
        label.font = Theme.body(10.5, weight: .semibold)
        label.textColor = Theme.categoryColor(for: name)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Indent to line up with row text, with a little air above each group.
        let wrapper = NSView()
        label.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: wrapper.trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
        ])
        return wrapper
    }

    /// Flip between last-edited and category order for this showing of the popover.
    @objc private func toggleSort() {
        sort = sort == .lastEdited ? .category : .lastEdited
    }

    /// Reflect the current sort in the header button: icon, tooltip, and active fill.
    private func updateSortButton() {
        guard let sortButton else { return }
        let grouped = sort == .category
        let symbol = grouped ? "folder" : "clock"
        let tip = grouped ? "Grouped by category (click to sort by last edited)" : "Sorted by last edited (click to group by category)"
        sortButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        sortButton.toolTip = tip
        sortButton.isActive = grouped
        sortButton.contentTintColor = grouped ? Theme.accentBorder : Theme.iconStroke
    }

    @objc private func addNote() {
        onRequestClose?()
        NoteWindowController.showNew()
    }

    /// Start a checkbox list: an ordinary note pre-filled with one empty task item.
    @objc private func addChecklist() {
        onRequestClose?()
        NoteWindowController.showNew(body: TaskList.newItemPrefix, docType: .checklist)
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
