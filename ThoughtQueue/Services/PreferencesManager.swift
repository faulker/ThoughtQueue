import Cocoa
import ServiceManagement

/// A global-hotkey binding (CGEvent keycode + modifier flags).
struct KeyBinding {
    let keyCode: Int64
    let modifiers: CGEventFlags

    static let defaultQuickCapture = KeyBinding(keyCode: 11, modifiers: [.maskCommand, .maskShift])               // Cmd+Shift+B
    static let defaultDetailedCapture = KeyBinding(keyCode: 11, modifiers: [.maskCommand, .maskShift, .maskAlternate]) // Cmd+Shift+Option+B
}

extension Notification.Name {
    /// Posted when the note editor font changes, so open views can re-render.
    static let editorFontDidChange = Notification.Name("editorFontDidChange")
    /// Posted when the interface font family or text size changes, so views that can rebuild
    /// themselves (the popover) pick it up without a relaunch.
    static let uiFontDidChange = Notification.Name("uiFontDidChange")
    /// Posted when the "keep notes on top" preference changes, so open note windows
    /// can update their window level immediately.
    static let noteAlwaysOnTopDidChange = Notification.Name("noteAlwaysOnTopDidChange")
    /// Posted when the settings-sync toggle flips, so the sync mirror can start or stop.
    static let syncSettingsEnabledDidChange = Notification.Name("syncSettingsEnabledDidChange")
    /// Posted when the update-check toggle or interval changes, so the scheduler re-arms.
    static let updateCheckSettingsDidChange = Notification.Name("updateCheckSettingsDidChange")
    /// Posted when the storage mode, S3 connection settings, secret, or sync triggers change,
    /// so the store root and the sync engine can reconfigure.
    static let syncConfigDidChange = Notification.Name("syncConfigDidChange")
}

/// Where notes live. `local` is a plain folder (no S3), `s3` keeps a hidden cache folder in
/// Application Support that mirrors the bucket, and `both` syncs the user's chosen folder.
enum StorageMode: String, CaseIterable {
    case local, s3, both
}

/// How clicking a note in the UI behaves.
enum ClickBehavior: String {
    case openCommand    // run the default open-with action
    case renderMarkdown // render the markdown in-app
    case editRaw        // open a raw editor in-app
}

/// The app's appearance override. `system` (the default) just follows macOS; `light`/`dark`
/// pin `NSApp.appearance` regardless of the system setting.
enum ThemeMode: String {
    case light, dark, system
}

/// How the note editor's body text box enters edit mode when a note opens.
enum NoteEditMode: String {
    case doubleClick  // open in view mode; double-click (or type/paste) to edit
    case singleClick  // open in view mode; a single click enters edit
    case alwaysEdit   // open directly in raw-edit mode
}

/// What the Cmd+Q shortcut does.
enum CmdQAction: String, CaseIterable {
    case quit       // quit the app (asking first when `confirmQuit` is on)
    case closeNote  // close the front window, never quitting
    case nothing
}

/// How the menu bar popover orders its notes when the search field is empty.
enum PopoverSort: String, CaseIterable {
    case lastEdited  // newest edit first
    case category    // grouped by category, newest edit first within each group
}

/// UserDefaults-backed app configuration. Never writes anything into the store folder.
final class PreferencesManager {
    static let shared = PreferencesManager()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let quickCaptureKeyCode = "quickCaptureKeyCode"
        static let quickCaptureModifiers = "quickCaptureModifiers"
        static let detailedCaptureKeyCode = "detailedCaptureKeyCode"
        static let detailedCaptureModifiers = "detailedCaptureModifiers"
        static let storeBookmark = "storeFolderBookmark"
        static let storePath = "storeFolderPath"
        static let workingDocPath = "workingDocumentPath"
        static let clickBehavior = "clickBehavior"
        static let noteEditMode = "noteEditMode"
        static let cmdQAction = "cmdQAction"
        static let confirmQuit = "confirmQuit"
        static let popoverSort = "popoverSort"
        static let toastTimeout = "toastTimeout"
        static let openWithActions = "openWithActions"
        static let autoIntelEnabled = "autoIntelEnabled"
        static let editorFontName = "editorFontName"
        static let editorFontSize = "editorFontSize"
        static let uiFontFamily = "uiFontFamily"
        static let uiFontScale = "uiFontScale"
        static let noteAlwaysOnTop = "noteAlwaysOnTop"
        static let noteWindowWidth = "noteWindowWidth"
        static let noteWindowHeight = "noteWindowHeight"
        static let noteNavigatorWidth = "noteNavigatorWidth"
        static let syncSettings = "syncSettingsEnabled"
        static let autoUpdateCheckEnabled = "autoUpdateCheckEnabled"
        static let updateCheckIntervalHours = "updateCheckIntervalHours"
        static let lastUpdateCheckAt = "lastUpdateCheckAt"
        static let themeMode = "themeMode"
        static let lightThemeID = "lightThemeID"
        static let darkThemeID = "darkThemeID"
        static let storageMode = "storageMode"
        static let s3Endpoint = "s3Endpoint"
        static let s3Region = "s3Region"
        static let s3Bucket = "s3Bucket"
        static let s3Prefix = "s3Prefix"
        static let s3UsePathStyle = "s3UsePathStyle"
        static let s3AccessKeyID = "s3AccessKeyID"
        static let syncOnChange = "syncOnChange"
        static let syncAtLaunch = "syncAtLaunch"
        static let syncOnInterval = "syncOnInterval"
        static let syncInterval = "syncInterval"
    }

    private init() {}

    // MARK: - Settings sync

    /// Keys that are safe to mirror into the store folder for cross-device sync.
    /// Deliberately a whitelist: device-local values (the store bookmark/path, the working
    /// document's absolute path, and the sync toggle itself) are never included, so they can
    /// never leak between machines even if the synced file is edited by hand.
    static let syncableKeys: [String] = [
        Keys.quickCaptureKeyCode, Keys.quickCaptureModifiers,
        Keys.detailedCaptureKeyCode, Keys.detailedCaptureModifiers,
        Keys.clickBehavior, Keys.noteEditMode, Keys.cmdQAction, Keys.confirmQuit,
        Keys.popoverSort,
        Keys.toastTimeout, Keys.openWithActions, Keys.autoIntelEnabled,
        Keys.editorFontName, Keys.editorFontSize,
        Keys.uiFontFamily, Keys.uiFontScale,
        Keys.noteAlwaysOnTop, Keys.noteWindowWidth, Keys.noteWindowHeight,
        Keys.noteNavigatorWidth,
        Keys.autoUpdateCheckEnabled, Keys.updateCheckIntervalHours,
        Keys.themeMode, Keys.lightThemeID, Keys.darkThemeID,
    ]

    /// Whether syncable settings are mirrored into the store folder so other devices pointed at
    /// the same (cloud-synced) folder pick them up. On by default; when off, settings stay in
    /// local UserDefaults only. The flag itself is always local and never synced.
    var syncSettingsEnabled: Bool {
        get { defaults.object(forKey: Keys.syncSettings) == nil ? true : defaults.bool(forKey: Keys.syncSettings) }
        set {
            defaults.set(newValue, forKey: Keys.syncSettings)
            NotificationCenter.default.post(name: .syncSettingsEnabledDidChange, object: nil)
        }
    }

    // MARK: - Hotkeys

    var quickCaptureKey: KeyBinding {
        get { loadBinding(keyCodeKey: Keys.quickCaptureKeyCode, modifiersKey: Keys.quickCaptureModifiers, default: .defaultQuickCapture) }
        set { saveBinding(newValue, keyCodeKey: Keys.quickCaptureKeyCode, modifiersKey: Keys.quickCaptureModifiers) }
    }

    var detailedCaptureKey: KeyBinding {
        get { loadBinding(keyCodeKey: Keys.detailedCaptureKeyCode, modifiersKey: Keys.detailedCaptureModifiers, default: .defaultDetailedCapture) }
        set { saveBinding(newValue, keyCodeKey: Keys.detailedCaptureKeyCode, modifiersKey: Keys.detailedCaptureModifiers) }
    }

    private func loadBinding(keyCodeKey: String, modifiersKey: String, default fallback: KeyBinding) -> KeyBinding {
        guard defaults.object(forKey: keyCodeKey) != nil else { return fallback }
        let keyCode = Int64(defaults.integer(forKey: keyCodeKey))
        let modRaw: UInt64
        if let modString = defaults.string(forKey: modifiersKey) {
            modRaw = UInt64(modString) ?? fallback.modifiers.rawValue
        } else {
            modRaw = UInt64(bitPattern: Int64(defaults.integer(forKey: modifiersKey)))
        }
        return KeyBinding(keyCode: keyCode, modifiers: CGEventFlags(rawValue: modRaw))
    }

    private func saveBinding(_ binding: KeyBinding, keyCodeKey: String, modifiersKey: String) {
        defaults.set(Int(binding.keyCode), forKey: keyCodeKey)
        defaults.set(String(binding.modifiers.rawValue), forKey: modifiersKey)
    }

    // MARK: - Store location

    /// The chosen store folder. Persisted as a security-scoped bookmark (with a plain
    /// path fallback) so it survives relaunch on a non-sandboxed build.
    var storeURL: URL? {
        get {
            if let data = defaults.data(forKey: Keys.storeBookmark) {
                var stale = false
                if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) {
                    return url
                }
            }
            if let path = defaults.string(forKey: Keys.storePath) {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
            return nil
        }
        set {
            guard let url = newValue else {
                defaults.removeObject(forKey: Keys.storeBookmark)
                defaults.removeObject(forKey: Keys.storePath)
                return
            }
            defaults.set(url.path, forKey: Keys.storePath)
            if let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(data, forKey: Keys.storeBookmark)
            }
        }
    }

    /// Proposed default store location used by the first-run chooser.
    var defaultStoreURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return docs.appendingPathComponent("ThoughtQueue", isDirectory: true)
    }

    // MARK: - Storage mode and S3 sync

    /// The Keychain account the S3 secret key is filed under. Fixed (rather than keyed on the
    /// access key ID) so editing the access key ID never orphans or loses the stored secret.
    static let s3SecretAccount = "s3-secret-key"

    /// Default seconds between interval syncs.
    static let defaultSyncInterval: TimeInterval = 300

    /// Hidden cache folder that holds the notes in `.s3` mode.
    static var s3CacheURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("ThoughtQueue", isDirectory: true)
            .appendingPathComponent("S3Cache", isDirectory: true)
    }

    /// Resolves the store root a mode calls for: the S3 cache in `.s3` mode, otherwise the
    /// user's chosen folder (nil when none has been chosen yet). Pure so it is testable.
    static func effectiveStoreRoot(mode: StorageMode, storeURL: URL?, cacheURL: URL) -> URL? {
        switch mode {
        case .s3: return cacheURL
        case .local, .both: return storeURL
        }
    }

    /// The folder `NoteStore.rootURL` should point at for the current storage mode.
    var effectiveStoreURL: URL? {
        Self.effectiveStoreRoot(mode: storageMode, storeURL: storeURL, cacheURL: Self.s3CacheURL)
    }

    /// Where notes live and whether they sync. Defaults to `.local`.
    var storageMode: StorageMode {
        get { StorageMode(rawValue: defaults.string(forKey: Keys.storageMode) ?? "") ?? .local }
        set { setSyncValue(newValue.rawValue, forKey: Keys.storageMode) }
    }

    /// S3 service URL as typed, e.g. `https://s3.us-east-1.amazonaws.com`.
    var s3Endpoint: String {
        get { defaults.string(forKey: Keys.s3Endpoint) ?? "" }
        set { setSyncValue(newValue, forKey: Keys.s3Endpoint) }
    }

    /// S3 signing region. Empty means `us-east-1` (what MinIO and RustFS accept by default).
    var s3Region: String {
        get { defaults.string(forKey: Keys.s3Region) ?? "" }
        set { setSyncValue(newValue, forKey: Keys.s3Region) }
    }

    var s3Bucket: String {
        get { defaults.string(forKey: Keys.s3Bucket) ?? "" }
        set { setSyncValue(newValue, forKey: Keys.s3Bucket) }
    }

    /// Optional folder inside the bucket that notes live under.
    var s3Prefix: String {
        get { defaults.string(forKey: Keys.s3Prefix) ?? "" }
        set { setSyncValue(newValue, forKey: Keys.s3Prefix) }
    }

    /// Path-style addressing (MinIO/RustFS). Defaults to true since self-hosted services need it.
    var s3UsePathStyle: Bool {
        get { defaults.object(forKey: Keys.s3UsePathStyle) == nil ? true : defaults.bool(forKey: Keys.s3UsePathStyle) }
        set { setSyncValue(newValue, forKey: Keys.s3UsePathStyle) }
    }

    var s3AccessKeyID: String {
        get { defaults.string(forKey: Keys.s3AccessKeyID) ?? "" }
        set { setSyncValue(newValue, forKey: Keys.s3AccessKeyID) }
    }

    /// The stored connection settings as an `S3Config`, or nil when the endpoint is not a
    /// valid http(s) URL or the bucket or access key ID is empty.
    var s3Config: S3Config? {
        Self.makeS3Config(endpoint: s3Endpoint, region: s3Region, bucket: s3Bucket, prefix: s3Prefix,
                          usePathStyle: s3UsePathStyle, accessKeyID: s3AccessKeyID)
    }

    /// Builds an `S3Config` from raw field values, trimming whitespace. Pure so it is testable.
    static func makeS3Config(endpoint: String, region: String, bucket: String, prefix: String,
                             usePathStyle: Bool, accessKeyID: String) -> S3Config? {
        let trimmedEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBucket = bucket.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKeyID = accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRegion = region.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedEndpoint),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host != nil, !trimmedBucket.isEmpty, !trimmedKeyID.isEmpty else { return nil }
        return S3Config(endpoint: url,
                        region: trimmedRegion.isEmpty ? "us-east-1" : trimmedRegion,
                        bucket: trimmedBucket,
                        keyPrefix: prefix.trimmingCharacters(in: .whitespacesAndNewlines),
                        usePathStyle: usePathStyle,
                        accessKeyID: trimmedKeyID)
    }

    /// Reads the S3 secret key from the Keychain, or nil when none is stored.
    func s3SecretKey() throws -> String? {
        try KeychainStore().load(account: Self.s3SecretAccount)
    }

    /// Stores the S3 secret key in the Keychain; nil or empty deletes it. Posts `.syncConfigDidChange`.
    func setS3SecretKey(_ secret: String?) throws {
        let store = KeychainStore()
        if let secret, !secret.isEmpty {
            try store.save(secret, account: Self.s3SecretAccount)
        } else {
            try store.delete(account: Self.s3SecretAccount)
        }
        NotificationCenter.default.post(name: .syncConfigDidChange, object: nil)
    }

    /// Sync after local edits (debounced). On by default.
    var syncOnChange: Bool {
        get { defaults.object(forKey: Keys.syncOnChange) == nil ? true : defaults.bool(forKey: Keys.syncOnChange) }
        set { setSyncValue(newValue, forKey: Keys.syncOnChange) }
    }

    /// Sync once at launch. On by default.
    var syncAtLaunch: Bool {
        get { defaults.object(forKey: Keys.syncAtLaunch) == nil ? true : defaults.bool(forKey: Keys.syncAtLaunch) }
        set { setSyncValue(newValue, forKey: Keys.syncAtLaunch) }
    }

    /// Sync on a timer every `syncInterval` seconds. On by default.
    var syncOnInterval: Bool {
        get { defaults.object(forKey: Keys.syncOnInterval) == nil ? true : defaults.bool(forKey: Keys.syncOnInterval) }
        set { setSyncValue(newValue, forKey: Keys.syncOnInterval) }
    }

    /// Seconds between interval syncs. Defaults to 300; values under 30 are clamped up to 30.
    var syncInterval: TimeInterval {
        get {
            let stored = defaults.double(forKey: Keys.syncInterval)
            return stored > 0 ? max(30, stored) : Self.defaultSyncInterval
        }
        set { setSyncValue(newValue, forKey: Keys.syncInterval) }
    }

    /// Writes a sync-related default and announces it with `.syncConfigDidChange`.
    private func setSyncValue(_ value: Any, forKey key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: .syncConfigDidChange, object: nil)
    }

    // MARK: - Working document

    /// The designated default capture sink (a note's absolute path), if set.
    var workingDocumentURL: URL? {
        get {
            guard let path = defaults.string(forKey: Keys.workingDocPath) else { return nil }
            return URL(fileURLWithPath: path)
        }
        set {
            defaults.set(newValue?.path, forKey: Keys.workingDocPath)
            NotificationCenter.default.post(name: .notesDidChange, object: nil)
        }
    }

    // MARK: - Appearance

    /// The app's appearance override. `system` (the default) by setting `NSApp.appearance = nil`
    /// on read, so the app just follows macOS unless the user pins light or dark. Applying it is
    /// a side effect of the setter, both at launch and whenever Preferences changes it, so there
    /// is exactly one place this ever needs calling from.
    var themeMode: ThemeMode {
        get { ThemeMode(rawValue: defaults.string(forKey: Keys.themeMode) ?? "") ?? .system }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.themeMode)
            Self.applyThemeMode(newValue)
        }
    }

    /// Push `mode` onto the running app. Safe to call at any time, including at launch to apply
    /// a previously-stored non-default preference (the default `.system` needs no action, since
    /// `NSApp.appearance` already starts `nil`).
    static func applyThemeMode(_ mode: ThemeMode) {
        switch mode {
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .system: NSApp.appearance = nil
        }
    }

    /// Id of the palette used in light appearance (`ThemePalette.id`). nil = Organic Light.
    /// Setting it re-applies the themes so open windows repaint immediately.
    var lightThemeID: String? {
        get { defaults.string(forKey: Keys.lightThemeID) }
        set {
            defaults.set(newValue, forKey: Keys.lightThemeID)
            ThemeLibrary.shared.apply()
        }
    }

    /// Id of the palette used in dark appearance (`ThemePalette.id`). nil = Organic Dark.
    var darkThemeID: String? {
        get { defaults.string(forKey: Keys.darkThemeID) }
        set {
            defaults.set(newValue, forKey: Keys.darkThemeID)
            ThemeLibrary.shared.apply()
        }
    }

    // MARK: - Click behavior

    var clickBehavior: ClickBehavior {
        get { ClickBehavior(rawValue: defaults.string(forKey: Keys.clickBehavior) ?? "") ?? .renderMarkdown }
        set { defaults.set(newValue.rawValue, forKey: Keys.clickBehavior) }
    }

    /// How the note editor's body enters edit mode when a note window opens.
    var noteEditMode: NoteEditMode {
        get { NoteEditMode(rawValue: defaults.string(forKey: Keys.noteEditMode) ?? "") ?? .doubleClick }
        set { defaults.set(newValue.rawValue, forKey: Keys.noteEditMode) }
    }

    // MARK: - Cmd+Q

    /// What Cmd+Q does. Defaults to quitting.
    var cmdQAction: CmdQAction {
        get { CmdQAction(rawValue: defaults.string(forKey: Keys.cmdQAction) ?? "") ?? .quit }
        set { defaults.set(newValue.rawValue, forKey: Keys.cmdQAction) }
    }

    // MARK: - Popover

    /// Default sort for the menu bar popover's list. Each open starts from this. Defaults to
    /// last edited.
    var popoverSort: PopoverSort {
        get { PopoverSort(rawValue: defaults.string(forKey: Keys.popoverSort) ?? "") ?? .lastEdited }
        set { defaults.set(newValue.rawValue, forKey: Keys.popoverSort) }
    }

    /// Whether Cmd+Q asks before quitting. On by default.
    var confirmQuit: Bool {
        get { defaults.object(forKey: Keys.confirmQuit) == nil ? true : defaults.bool(forKey: Keys.confirmQuit) }
        set { defaults.set(newValue, forKey: Keys.confirmQuit) }
    }

    // MARK: - Note editor font

    /// Default size used when none is stored.
    static let defaultEditorFontSize: CGFloat = 13

    /// Resolve a font from a stored PostScript name + size, falling back to the system font.
    /// Pure helper so the resolution logic is testable without touching UserDefaults.
    static func resolveEditorFont(name: String?, size: Double) -> NSFont {
        let pointSize = size > 0 ? CGFloat(size) : defaultEditorFontSize
        if let name = name, let font = NSFont(name: name, size: pointSize) {
            return font
        }
        return .systemFont(ofSize: pointSize)
    }

    /// The font used when editing and rendering a note's body. Persisted as PostScript name + size.
    var editorFont: NSFont {
        get { Self.resolveEditorFont(name: defaults.string(forKey: Keys.editorFontName), size: defaults.double(forKey: Keys.editorFontSize)) }
        set {
            defaults.set(newValue.fontName, forKey: Keys.editorFontName)
            defaults.set(Double(newValue.pointSize), forKey: Keys.editorFontSize)
            NotificationCenter.default.post(name: .editorFontDidChange, object: nil)
        }
    }

    // MARK: - Interface font

    /// The text-size choices offered in Preferences, as a multiplier applied to every size the
    /// UI asks `Theme` for.
    static let uiFontScaleChoices: [(title: String, scale: Double)] = [
        ("Small (90%)", 0.9),
        ("Default (100%)", 1.0),
        ("Large (115%)", 1.15),
        ("Extra Large (130%)", 1.3),
        ("Huge (150%)", 1.5),
    ]

    /// Keep a stored (or hand-edited/synced) scale inside a range that still lays out sanely.
    /// Pure so it is testable without UserDefaults.
    static func clampUIFontScale(_ scale: Double) -> Double {
        guard scale > 0 else { return 1.0 }
        return min(max(scale, 0.8), 1.5)
    }

    /// The font family used for the app's own chrome (popover rows, buttons, settings, sidebar).
    /// `nil` means the bundled Figtree/Georgia pairing `Theme` ships with; `Theme.systemFamily`
    /// means the macOS system font. Anything else is an installed family name.
    var uiFontFamily: String? {
        get {
            let stored = defaults.string(forKey: Keys.uiFontFamily)
            return (stored?.isEmpty ?? true) ? nil : stored
        }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: Keys.uiFontFamily)
            } else {
                defaults.removeObject(forKey: Keys.uiFontFamily)
            }
            NotificationCenter.default.post(name: .uiFontDidChange, object: nil)
        }
    }

    /// Multiplier applied to every interface font size (and the layout metrics that have to grow
    /// with the text). 1.0 is the design's own sizing.
    var uiFontScale: Double {
        get {
            let stored = defaults.double(forKey: Keys.uiFontScale)
            return stored > 0 ? Self.clampUIFontScale(stored) : 1.0
        }
        set {
            defaults.set(Self.clampUIFontScale(newValue), forKey: Keys.uiFontScale)
            NotificationCenter.default.post(name: .uiFontDidChange, object: nil)
        }
    }

    // MARK: - Toast timeout

    var toastTimeout: TimeInterval {
        get {
            let v = defaults.double(forKey: Keys.toastTimeout)
            return v > 0 ? v : 8.0
        }
        set { defaults.set(newValue, forKey: Keys.toastTimeout) }
    }

    // MARK: - Notes always on top

    /// When true, note windows float above other apps' windows (NSWindow.level = .floating).
    /// Off by default. Changing it posts `.noteAlwaysOnTopDidChange` so open windows update live.
    var noteAlwaysOnTop: Bool {
        get { defaults.bool(forKey: Keys.noteAlwaysOnTop) }
        set {
            defaults.set(newValue, forKey: Keys.noteAlwaysOnTop)
            NotificationCenter.default.post(name: .noteAlwaysOnTopDidChange, object: nil)
        }
    }

    // MARK: - Note window size

    /// The default note window size, used until the user resizes a note window.
    static let defaultNoteWindowSize = NSSize(width: 460, height: 520)

    /// The last size the user resized a note window to, remembered so every subsequently
    /// opened note window uses it. Falls back to `defaultNoteWindowSize` when unset.
    var noteWindowSize: NSSize {
        get {
            let width = defaults.double(forKey: Keys.noteWindowWidth)
            let height = defaults.double(forKey: Keys.noteWindowHeight)
            guard width > 0, height > 0 else { return Self.defaultNoteWindowSize }
            return NSSize(width: width, height: height)
        }
        set {
            defaults.set(Double(newValue.width), forKey: Keys.noteWindowWidth)
            defaults.set(Double(newValue.height), forKey: Keys.noteWindowHeight)
        }
    }

    // MARK: - Note navigator width

    /// The default width of the note window's navigation panel.
    static let defaultNoteNavigatorWidth: CGFloat = 200

    /// The width of the note window's navigation panel, remembered when the user drags the
    /// divider. Clamped to the split view item's allowed thickness range. The panel's
    /// visibility is deliberately not persisted: it always starts hidden.
    var noteNavigatorWidth: CGFloat {
        get {
            let width = defaults.double(forKey: Keys.noteNavigatorWidth)
            guard width > 0 else { return Self.defaultNoteNavigatorWidth }
            return min(max(CGFloat(width), 160), 320)
        }
        set { defaults.set(Double(min(max(newValue, 160), 320)), forKey: Keys.noteNavigatorWidth) }
    }

    // MARK: - Auto-intel toggle

    var autoIntelEnabled: Bool {
        get { defaults.object(forKey: Keys.autoIntelEnabled) == nil ? true : defaults.bool(forKey: Keys.autoIntelEnabled) }
        set { defaults.set(newValue, forKey: Keys.autoIntelEnabled) }
    }

    // MARK: - Updates

    /// The interval used when nothing is stored yet, and the bounds a stored value is clamped to.
    static let defaultUpdateCheckIntervalHours = 24

    /// Whether ThoughtQueue checks GitHub Releases for a newer version at launch and on an
    /// interval. On by default. Changing it posts `.updateCheckSettingsDidChange` so
    /// `UpdateService` re-arms its timer immediately.
    var autoUpdateCheckEnabled: Bool {
        get { defaults.object(forKey: Keys.autoUpdateCheckEnabled) == nil ? true : defaults.bool(forKey: Keys.autoUpdateCheckEnabled) }
        set {
            defaults.set(newValue, forKey: Keys.autoUpdateCheckEnabled)
            NotificationCenter.default.post(name: .updateCheckSettingsDidChange, object: nil)
        }
    }

    /// How many hours between automatic update checks. Clamped to between an hour and a week so
    /// a hand-edited or synced value can't produce a runaway timer.
    var updateCheckIntervalHours: Int {
        get {
            let hours = defaults.integer(forKey: Keys.updateCheckIntervalHours)
            guard hours > 0 else { return Self.defaultUpdateCheckIntervalHours }
            return min(max(hours, 1), 168)
        }
        set {
            defaults.set(min(max(newValue, 1), 168), forKey: Keys.updateCheckIntervalHours)
            NotificationCenter.default.post(name: .updateCheckSettingsDidChange, object: nil)
        }
    }

    /// When the last update check completed, successful or not. Device-local: never synced,
    /// since another Mac's check says nothing about this one.
    var lastUpdateCheckAt: Date? {
        get {
            let stamp = defaults.double(forKey: Keys.lastUpdateCheckAt)
            return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
        }
        set { defaults.set(newValue?.timeIntervalSince1970 ?? 0, forKey: Keys.lastUpdateCheckAt) }
    }

    // MARK: - Open-with actions

    /// The user's configured open-with actions. There are no built-in defaults, so this is
    /// empty until the user adds one.
    var openWithActions: [OpenWithAction] {
        get {
            guard let data = defaults.data(forKey: Keys.openWithActions) else { return [] }
            return Self.decodeOpenWithActions(data)
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.openWithActions)
            }
        }
    }

    /// Decode stored open-with actions, treating unreadable data as an empty list.
    static func decodeOpenWithActions(_ data: Data) -> [OpenWithAction] {
        (try? JSONDecoder().decode([OpenWithAction].self, from: data)) ?? []
    }

    /// The default open-with action (first in the list) used by the open-command click behavior.
    var defaultOpenWithAction: OpenWithAction? {
        openWithActions.first
    }

    // MARK: - Start at login

    var startAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                NSLog("Failed to \(newValue ? "enable" : "disable") start at login: \(error)")
            }
        }
    }
}
