import Cocoa

/// A preset color the user can pick for a category. Stored by raw name in the folder's entry in
/// `.thoughtqueue/metadata.json` (see `NoteMetadataStore.FolderEntry.color`), so the raw values
/// are a sync format: the Android app has the same table under the same names. A category with
/// no stored color falls back to its automatic tint (`Theme.categoryTint(for:)`).
enum CategoryColor: String, CaseIterable {
    case red, orange, yellow, green, teal, blue, purple, pink, gray

    /// The name shown in the color menu.
    var displayName: String {
        rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }

    /// Hex pair (light appearance, dark appearance). The light values are deep enough to read on
    /// the cream and near-white surfaces, the dark values light enough for the dark surfaces.
    var hexPair: (light: String, dark: String) {
        switch self {
        case .red: return ("#b3261e", "#f28b82")
        case .orange: return ("#b35400", "#f6ad55")
        case .yellow: return ("#806500", "#e8c547")
        case .green: return ("#2e7d32", "#81c784")
        case .teal: return ("#00796b", "#4db6ac")
        case .blue: return ("#1e5fb3", "#82b1ff")
        case .purple: return ("#6a3fb5", "#b39ddb")
        case .pink: return ("#ad1457", "#f48fb1")
        case .gray: return ("#5f6368", "#b0b3b8")
        }
    }

    /// Text color for the category's name, resolved per appearance at draw time.
    var textColor: NSColor {
        NSColor(light: NSColor(hex: hexPair.light), dark: NSColor(hex: hexPair.dark))
    }

    /// A small rounded swatch for menu items, filled with `color`.
    static func swatchImage(_ color: NSColor, size: CGFloat = 12) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).fill()
            return true
        }
        return image
    }
}
