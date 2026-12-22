import AppKit
import SwiftUI

// MARK: - Thèmes

/// Apparence des fenêtres. `system` garde les couleurs de macOS (clair ou sombre, couleur d'accent de l'utilisateur).
enum Theme: String, CaseIterable, Identifiable {
    case system, aurora, sand
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return String(localized: "Automatique (macOS)")
        case .aurora: return String(localized: "Aurore")
        case .sand: return String(localized: "Sable")
        }
    }

    private struct Palette {
        let dark: Bool
        let chrome: UInt32, sidebar: UInt32, content: UInt32, field: UInt32, accent: UInt32
    }

    private var palette: Palette? {
        switch self {
        case .system: return nil
        // Nuit bleutée, accent turquoise
        case .aurora: return Palette(dark: true, chrome: 0x18213A, sidebar: 0x131B30, content: 0x0F1627, field: 0x0B1120, accent: 0x2CC9B5)
        // Papier crème, accent terre cuite
        case .sand: return Palette(dark: false, chrome: 0xF1E6D3, sidebar: 0xEADCC5, content: 0xFCF7EE, field: 0xFFFCF6, accent: 0xB4532A)
        }
    }

    static func ns(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// Disposition de la fenêtre.
    enum Layout {
        case classic      // adresse, commandes, volet à gauche
        case mirrored     // volet à droite, commandes en bas
        case fullSidebar  // volet sur toute la hauteur, commandes au-dessus de l'adresse
    }
    var layout: Layout {
        switch self {
        case .system: return .classic
        case .aurora: return .mirrored
        case .sand: return .fullSidebar
        }
    }
    /// Le volet pleine hauteur laisse moins de place aux barres : fenêtre un peu plus large.
    var minWidth: CGFloat { layout == .fullSidebar ? 840 : 640 }

    // MARK: Symboles des boutons

    /// Symbole d'un bouton de barre d'outils, dans le style du thème.
    func symbol(_ name: String) -> String {
        let map: [String: String]
        switch self {
        case .system: return name
        case .aurora:
            map = ["arrow.backward": "chevron.backward", "arrow.forward": "chevron.forward", "arrow.up": "chevron.up",
                   "arrow.clockwise": "arrow.triangle.2.circlepath", "doc.on.doc": "square.on.square",
                   "doc.on.clipboard": "clipboard", "character.cursor.ibeam": "pencil.line", "trash": "xmark.bin",
                   "square.and.arrow.up": "paperplane", "plus.circle.fill": "plus.square.dashed"]
        case .sand:
            map = ["arrow.backward": "arrowshape.backward.fill", "arrow.forward": "arrowshape.forward.fill",
                   "arrow.up": "arrowshape.up.fill", "arrow.clockwise": "arrow.clockwise.circle.fill",
                   "doc.on.doc": "doc.on.doc.fill", "doc.on.clipboard": "doc.on.clipboard.fill",
                   "character.cursor.ibeam": "pencil", "trash": "trash.fill",
                   "square.and.arrow.up": "square.and.arrow.up.fill"]
        }
        return map[name] ?? name
    }
    var symbolWeight: Font.Weight { self == .aurora ? .light : self == .sand ? .semibold : .regular }

    /// Apparence claire ou sombre imposée par le thème ; nil = celle de macOS.
    var appearance: NSAppearance? { palette.flatMap { NSAppearance(named: $0.dark ? .darkAqua : .aqua) } }

    /// Couleurs propres au thème ; nil = rendu standard de macOS.
    var chrome: Color? { palette.map { Color(nsColor: Self.ns($0.chrome)) } }
    var sidebar: Color? { palette.map { Color(nsColor: Self.ns($0.sidebar)) } }
    var tint: Color? { palette.map { Color(nsColor: Self.ns($0.accent)) } }
    var windowColor: NSColor? { palette.map { Self.ns($0.chrome) } }

    var content: Color { Color(nsColor: palette.map { Self.ns($0.content) } ?? .textBackgroundColor) }
    var field: Color { Color(nsColor: palette.map { Self.ns($0.field) } ?? .textBackgroundColor) }
    var accent: Color { tint ?? .accentColor }
    var nsAccent: NSColor { palette.map { Self.ns($0.accent) } ?? .controlAccentColor }
}

/// Thème choisi, commun à toutes les fenêtres et mémorisé.
@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    private static let key = "theme"

    @Published var theme: Theme {
        didSet {
            UserDefaults.standard.set(theme.rawValue, forKey: Self.key)
            apply()
        }
    }

    private init() {
        theme = Theme(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .system
    }

    /// Menus, alertes et fenêtres secondaires suivent aussi le mode clair ou sombre du thème.
    func apply() { NSApp.appearance = theme.appearance }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.system }

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

struct ThemePicker: View {
    @ObservedObject private var store = ThemeStore.shared
    var body: some View {
        Picker("Thème", selection: $store.theme) {
            ForEach(Theme.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
    }
}
