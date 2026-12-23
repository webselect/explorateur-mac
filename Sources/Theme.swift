import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Thèmes

/// Apparence des fenêtres. `system` garde les couleurs de macOS (clair ou sombre, couleur d'accent de l'utilisateur).
/// Un thème n'est que des données (voir themes/README.md) : jamais de code, d'image ni d'adresse à charger.
struct Theme: Identifiable, Hashable {
    let id: String
    var name: String
    var author = ""
    var palette: Palette?
    var layout = Layout.classic
    var icons: Icons?
    var symbols: [String: String] = [:]
    var weight = Weight.regular

    struct Palette: Hashable {
        let dark: Bool
        let chrome: UInt32, sidebar: UInt32, content: UInt32, field: UInt32, accent: UInt32
    }

    /// Icônes de dossiers et de documents ; nil = celles de macOS.
    struct Icons: Hashable {
        enum Style: String, Codable, CaseIterable { case outline, paper }
        var style: Style
        var folder: UInt32, folder2: UInt32
    }

    /// Disposition de la fenêtre.
    enum Layout: String, Codable, CaseIterable {
        case classic      // adresse, commandes, volet à gauche
        case mirrored     // volet à droite, commandes en bas
        case fullSidebar  // volet sur toute la hauteur, commandes au-dessus de l'adresse
    }

    enum Weight: String, Codable, CaseIterable { case light, regular, semibold }

    // MARK: Thèmes fournis

    static let system = Theme(id: "system", name: "")
    // Nuit bleutée, accent turquoise
    static let aurora = Theme(
        id: "aurora", name: "",
        palette: Palette(dark: true, chrome: 0x18213A, sidebar: 0x131B30, content: 0x0F1627, field: 0x0B1120, accent: 0x2CC9B5),
        layout: .mirrored, icons: Icons(style: .outline, folder: 0x4BE3CF, folder2: 0x7C6CF2),
        symbols: ["back": "chevron.backward", "forward": "chevron.forward", "up": "chevron.up",
                  "refresh": "arrow.triangle.2.circlepath", "copy": "square.on.square", "paste": "clipboard",
                  "rename": "pencil.line", "delete": "xmark.bin", "share": "paperplane", "new": "plus.square.dashed"],
        weight: .light)
    // Papier crème, accent terre cuite
    static let sand = Theme(
        id: "sand", name: "",
        palette: Palette(dark: false, chrome: 0xF1E6D3, sidebar: 0xEADCC5, content: 0xFCF7EE, field: 0xFFFCF6, accent: 0xB4532A),
        layout: .fullSidebar, icons: Icons(style: .paper, folder: 0xE3A662, folder2: 0xC98443),
        symbols: ["back": "arrowshape.backward.fill", "forward": "arrowshape.forward.fill", "up": "arrowshape.up.fill",
                  "refresh": "arrow.clockwise.circle.fill", "copy": "doc.on.doc.fill", "paste": "doc.on.clipboard.fill",
                  "rename": "pencil", "delete": "trash.fill", "share": "square.and.arrow.up.fill"],
        weight: .semibold)
    static let builtIn = [system, aurora, sand]
    var isBuiltIn: Bool { Self.builtIn.contains { $0.id == id } }

    var title: String {
        switch id {
        case "system": return String(localized: "Automatique (macOS)")
        case "aurora": return String(localized: "Aurore")
        case "sand": return String(localized: "Sable")
        default: return name
        }
    }

    // MARK: Valeurs utilisées par les vues

    static func ns(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// Le volet pleine hauteur laisse moins de place aux barres : fenêtre un peu plus large.
    var minWidth: CGFloat { layout == .fullSidebar ? 840 : 640 }

    /// Boutons modifiables par un thème : nom dans le fichier -> symbole d'origine
    static let buttons: KeyValuePairs = [
        "back": "arrow.backward", "forward": "arrow.forward", "up": "arrow.up", "refresh": "arrow.clockwise",
        "new": "plus.circle.fill", "cut": "scissors", "copy": "doc.on.doc", "paste": "doc.on.clipboard",
        "rename": "character.cursor.ibeam", "share": "square.and.arrow.up", "delete": "trash",
    ]
    private static let buttonOf = Dictionary(uniqueKeysWithValues: buttons.map { ($0.value, $0.key) })

    /// Symbole d'un bouton de barre d'outils, dans le style du thème.
    func symbol(_ name: String) -> String { Self.buttonOf[name].flatMap { symbols[$0] } ?? name }
    var symbolWeight: Font.Weight {
        switch weight {
        case .light: return .light
        case .regular: return .regular
        case .semibold: return .semibold
        }
    }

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

// MARK: - Fichier de thème (.explorateurtheme, du JSON)

struct ThemeFile: Codable {
    var format = 1
    var id: String
    var name: String
    var author: String?
    var appearance: String
    var colors: Colors
    var layout: Theme.Layout?
    var icons: Icons?
    var symbolWeight: Theme.Weight?
    var symbols: [String: String]?

    struct Colors: Codable { var chrome, sidebar, content, field, accent: String }
    struct Icons: Codable { var style: String; var folder: String?; var folder2: String? }

    static let ext = "explorateurtheme"
    static let maxSize = 64 * 1024
    static let type = UTType("io.github.webselect.explorateur.theme") ?? UTType(filenameExtension: ext, conformingTo: .json) ?? .json

    enum Problem: LocalizedError {
        case unreadable, version, field(String)
        var errorDescription: String? {
            switch self {
            case .unreadable: return String(localized: "Ce fichier n'est pas un thème d'Explorateur.")
            case .version: return String(localized: "Ce thème demande une version plus récente d'Explorateur.")
            case .field(let f): return String(localized: "Valeur incorrecte dans le thème : \(f)")
            }
        }
    }

    /// Lit et vérifie tout : un thème peut venir de n'importe qui.
    static func read(_ data: Data) throws -> Theme {
        guard data.count <= maxSize else { throw Problem.unreadable }
        struct Header: Decodable { let format: Int }
        guard let head = try? JSONDecoder().decode(Header.self, from: data) else { throw Problem.unreadable }
        guard head.format == 1 else { throw Problem.version }
        do { return try JSONDecoder().decode(ThemeFile.self, from: data).theme() }
        catch let DecodingError.keyNotFound(key, _) { throw Problem.field(key.stringValue) }
        catch let DecodingError.typeMismatch(_, c) { throw Problem.field(c.codingPath.last?.stringValue ?? "?") }
        catch let DecodingError.dataCorrupted(c) { throw Problem.field(c.codingPath.last?.stringValue ?? "?") }
    }

    static func read(contentsOf url: URL) throws -> Theme {
        guard let h = try? FileHandle(forReadingFrom: url) else { throw Problem.unreadable }
        defer { try? h.close() }
        return try read((try? h.read(upToCount: maxSize + 1)) ?? Data())
    }

    /// L'identifiant sert de nom de fichier : lettres minuscules, chiffres et tirets seulement.
    static func isValidID(_ s: String) -> Bool {
        s.range(of: "^[a-z0-9][a-z0-9-]{1,47}$", options: .regularExpression) != nil && !Theme.builtIn.contains { $0.id == s }
    }

    private static func color(_ s: String, _ field: String) throws -> UInt32 {
        guard s.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil, let v = UInt32(s.dropFirst(), radix: 16)
        else { throw Problem.field(field) }
        return v
    }

    private static func text(_ s: String, _ field: String) throws -> String {
        let clean = s.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, clean.count <= 40 else { throw Problem.field(field) }
        return clean
    }

    private func theme() throws -> Theme {
        guard Self.isValidID(id) else { throw Problem.field("id") }
        guard ["light", "dark"].contains(appearance) else { throw Problem.field("appearance") }
        var t = Theme(id: id, name: try Self.text(name, "name"))
        if let author, !author.isEmpty { t.author = try Self.text(author, "author") }
        t.palette = Theme.Palette(dark: appearance == "dark",
                                  chrome: try Self.color(colors.chrome, "chrome"), sidebar: try Self.color(colors.sidebar, "sidebar"),
                                  content: try Self.color(colors.content, "content"), field: try Self.color(colors.field, "field"),
                                  accent: try Self.color(colors.accent, "accent"))
        t.layout = layout ?? .classic
        t.weight = symbolWeight ?? .regular
        if let icons, icons.style != "system" {
            guard let style = Theme.Icons.Style(rawValue: icons.style) else { throw Problem.field("style") }
            let main = try Self.color(icons.folder ?? colors.accent, "folder")
            t.icons = Theme.Icons(style: style, folder: main, folder2: try icons.folder2.map { try Self.color($0, "folder2") } ?? main)
        }
        for (button, symbol) in symbols ?? [:] {
            guard Theme.buttons.contains(where: { $0.key == button }) else { throw Problem.field(button) }
            // Un symbole absent de cette version de macOS garde l'icône d'origine
            if symbol.count <= 80, NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil { t.symbols[button] = symbol }
        }
        return t
    }

    /// Fichier correspondant à un thème, pour servir de point de départ.
    init(_ t: Theme, id: String, name: String) {
        func hex(_ v: UInt32) -> String { String(format: "#%06X", v) }
        let p = t.palette ?? Theme.Palette(dark: false, chrome: 0xF6F6F6, sidebar: 0xECECEC, content: 0xFFFFFF, field: 0xFFFFFF, accent: 0x0A6CFF)
        self.id = id
        self.name = name
        author = ""
        appearance = p.dark ? "dark" : "light"
        colors = Colors(chrome: hex(p.chrome), sidebar: hex(p.sidebar), content: hex(p.content), field: hex(p.field), accent: hex(p.accent))
        layout = t.layout
        icons = t.icons.map { Icons(style: $0.style.rawValue, folder: hex($0.folder), folder2: hex($0.folder2)) } ?? Icons(style: "system")
        symbolWeight = t.weight
        symbols = Dictionary(uniqueKeysWithValues: Theme.buttons.map { ($0.key, t.symbols[$0.key] ?? $0.value) })
    }

    func data() -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try? e.encode(self)
    }
}

// MARK: - Thème choisi et thèmes installés

/// Thème choisi, commun à toutes les fenêtres et mémorisé.
@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    private static let key = "theme"

    @Published var theme: Theme {
        didSet {
            UserDefaults.standard.set(theme.id, forKey: Self.key)
            apply()
        }
    }
    @Published private(set) var installed: [Theme]
    var all: [Theme] { Theme.builtIn + installed }

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Explorateur/Themes", isDirectory: true)

    private static func file(_ id: String) -> URL { folder.appendingPathComponent(id + "." + ThemeFile.ext) }

    private init() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        let list = files.filter { $0.pathExtension == ThemeFile.ext }.compactMap { try? ThemeFile.read(contentsOf: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        installed = list
        let id = UserDefaults.standard.string(forKey: Self.key)
        theme = (Theme.builtIn + list).first { $0.id == id } ?? .system
    }

    /// Menus, alertes et fenêtres secondaires suivent aussi le mode clair ou sombre du thème.
    func apply() { NSApp.appearance = theme.appearance }

    // MARK: Installer, créer, retirer

    /// Demande toujours avant d'installer : le fichier peut venir d'un lien ou d'un courriel.
    func install(from url: URL) {
        do { confirmInstall(try ThemeFile.read(contentsOf: url), try Data(contentsOf: url)) } catch { show(error) }
    }

    /// Lien « Installer » de la galerie : explorateur://theme/IDENTIFIANT. Seule la galerie du site est consultée.
    func installFromGallery(_ id: String) {
        guard ThemeFile.isValidID(id) else { return show(ThemeFile.Problem.unreadable) }
        guard let url = URL(string: "\(Licensing.siteURL)/theme-files/\(id).\(ThemeFile.ext)") else { return }
        Task {
            do {
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                request.setValue("Explorateur", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ThemeFile.Problem.unreadable }
                let theme = try ThemeFile.read(data)
                guard theme.id == id else { throw ThemeFile.Problem.field("id") }
                confirmInstall(theme, data)
            } catch { show(error) }
        }
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [ThemeFile.type]
        panel.prompt = String(localized: "Installer")
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url { install(from: url) }
    }

    private func confirmInstall(_ t: Theme, _ data: Data) {
        let replaces = installed.contains { $0.id == t.id }
        let alert = NSAlert()
        alert.messageText = replaces ? String(localized: "Remplacer le thème « \(t.name) » ?") : String(localized: "Installer le thème « \(t.name) » ?")
        var lines = t.author.isEmpty ? [] : [String(localized: "Auteur : \(t.author)")]
        lines.append(String(localized: "Un thème change seulement l'apparence. Il ne contient aucun programme."))
        alert.informativeText = lines.joined(separator: "\n\n")
        alert.addButton(withTitle: replaces ? String(localized: "Remplacer") : String(localized: "Installer"))
        alert.addButton(withTitle: String(localized: "action.cancel", defaultValue: "Annuler")).keyEquivalent = "\u{1b}"
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try data.write(to: Self.file(t.id), options: .atomic)
            installed = (installed.filter { $0.id != t.id } + [t]).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            theme = t
        } catch { show(error) }
    }

    /// Enregistre le thème actuel dans un nouveau fichier, à modifier dans un éditeur de texte.
    func createFromCurrent() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [ThemeFile.type]
        panel.nameFieldStringValue = String(localized: "Mon thème") + "." + ThemeFile.ext
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = String(url.deletingPathExtension().lastPathComponent.prefix(40))
        // Identifiant tiré du nom : « Mon thème » -> mon-theme-4f2a
        let latin = name.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? name
        let slug = latin.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(40)
        let id = (slug.isEmpty ? "theme" : String(slug)) + String(format: "-%04x", UInt16.random(in: .min ... .max))
        do {
            guard let data = ThemeFile(theme, id: id, name: name).data() else { return }
            try data.write(to: url, options: .atomic)
            if let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
                NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
            }
        } catch { show(error) }
    }

    /// Retire le thème choisi ; son fichier va à la corbeille.
    func removeCurrent() {
        let t = theme
        guard !t.isBuiltIn else { return }
        do {
            try FileManager.default.trashItem(at: Self.file(t.id), resultingItemURL: nil)
            theme = .system
            installed.removeAll { $0.id == t.id }
        } catch { show(error) }
    }

    func openGallery() { if let url = URL(string: "\(Licensing.siteURL)/themes") { NSWorkspace.shared.open(url) } }

    private func show(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Le thème n'a pas pu être installé")
        alert.informativeText = error.localizedDescription
        NSApp.activate()
        alert.runModal()
    }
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
            ForEach(store.all) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        Button("Trouver ou créer des thèmes…") { store.openGallery() }
    }
}
