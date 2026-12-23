import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Icônes des thèmes
// Dessins originaux (tracés vectoriels) : dossiers et documents. Les apps, les disques et les paquets
// gardent leur propre icône, pour qu'on les reconnaisse.

enum ThemeIcon: Hashable {
    case folder(glyph: String?)
    case document(DocKind)

    enum DocKind: String {
        case text, image, video, audio, pdf, archive, code, other
        var symbol: String? {
            switch self {
            case .text: return "text.alignleft"
            case .image: return "photo"
            case .video: return "play.fill"
            case .audio: return "music.note"
            case .pdf: return "book.closed.fill"
            case .archive: return "archivebox.fill"
            case .code: return "chevron.left.forwardslash.chevron.right"
            case .other: return nil
            }
        }
        var hue: UInt32 {
            switch self {
            case .text: return 0x5B8DEF
            case .image: return 0x3FA66B
            case .video: return 0x9A6BD8
            case .audio: return 0xD9649A
            case .pdf: return 0xD9534A
            case .archive: return 0xC08A2E
            case .code: return 0x3A9DB0
            case .other: return 0x8A8F99
            }
        }
    }

    /// Icône du thème pour un élément ; nil = garder l'icône de macOS.
    init?(url: URL) {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isVolumeKey, .isAliasFileKey, .isSymbolicLinkKey])
        guard let v, v.isVolume != true else { return nil }
        var isDir = v.isDirectory == true, isPackage = v.isPackage == true
        if v.isAliasFile == true || v.isSymbolicLink == true, let t = FileItem.folderTarget(of: url) {
            isDir = true
            isPackage = t.isPackage
        }
        if isPackage { return nil }
        if isDir {
            self = .folder(glyph: Self.folderGlyphs[url.standardizedFileURL.path])
            return
        }
        guard let type = UTType(filenameExtension: url.pathExtension) else { self = .document(.other); return }
        if type.conforms(to: .application) || type.conforms(to: .diskImage) { return nil }
        let kinds: [(UTType, DocKind)] = [
            (.pdf, .pdf), (.image, .image), (.movie, .video), (.audio, .audio), (.archive, .archive),
            (.sourceCode, .code), (.script, .code), (.json, .code), (.xml, .code), (.html, .code),
            (.text, .text), (.compositeContent, .text), (.spreadsheet, .text), (.presentation, .text),
        ]
        self = .document(kinds.first { type.conforms(to: $0.0) }?.1 ?? .other)
    }

    private static let folderGlyphs: [String: String] = {
        let fm = FileManager.default
        var map: [String: String] = ["/Applications": "square.grid.2x2.fill",
                                     fm.homeDirectoryForCurrentUser.standardizedFileURL.path: "house.fill"]
        let dirs: [(FileManager.SearchPathDirectory, String)] = [
            (.desktopDirectory, "menubar.dock.rectangle"), (.downloadsDirectory, "arrow.down"),
            (.documentDirectory, "doc.text.fill"), (.picturesDirectory, "photo.fill"),
            (.musicDirectory, "music.note"), (.moviesDirectory, "film.fill"),
        ]
        for (d, s) in dirs { if let u = fm.urls(for: d, in: .userDomainMask).first { map[u.standardizedFileURL.path] = s } }
        return map
    }()

    // MARK: Dessin (grille de 64 points, redessiné à chaque taille)

    func image(_ icons: Theme.Icons) -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { _ in
            switch (self, icons.style) {
            case (.folder(let glyph), .outline): Self.outlineFolder(glyph, icons)
            case (.folder(let glyph), .paper): Self.paperFolder(glyph, icons)
            case (.document(let kind), .outline): Self.outlineDocument(kind)
            case (.document(let kind), .paper): Self.paperDocument(kind, icons)
            }
            return true
        }
    }

    private static func darker(_ hex: UInt32, _ amount: CGFloat) -> NSColor {
        Theme.ns(hex).blended(withFraction: amount, of: .black) ?? Theme.ns(hex)
    }
    /// Ton foncé du dossier, mêlé aux couleurs des documents et du volet pour les accorder au thème
    static func shade(_ icons: Theme.Icons?) -> NSColor { darker(icons?.folder2 ?? 0x8A8F99, 0.32) }

    private static func symbol(_ name: String?, in rect: NSRect, color: NSColor) {
        guard let name, let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 40, weight: .semibold).applying(.init(paletteColors: [color]))) else { return }
        let s = base.size, k = min(rect.width / s.width, rect.height / s.height)
        let w = s.width * k, h = s.height * k
        base.draw(in: NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
    }

    /// Contour de dossier avec onglet à gauche.
    private static func folderPath(_ r: NSRect, tab: CGFloat, radius: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        let body = r.maxY - tab
        p.move(to: NSPoint(x: r.minX, y: r.midY))
        p.appendArc(from: NSPoint(x: r.minX, y: r.maxY), to: NSPoint(x: r.midX, y: r.maxY), radius: radius)
        p.line(to: NSPoint(x: r.minX + r.width * 0.36, y: r.maxY))
        p.line(to: NSPoint(x: r.minX + r.width * 0.48, y: body))
        p.appendArc(from: NSPoint(x: r.maxX, y: body), to: NSPoint(x: r.maxX, y: r.midY), radius: radius)
        p.appendArc(from: NSPoint(x: r.maxX, y: r.minY), to: NSPoint(x: r.midX, y: r.minY), radius: radius)
        p.appendArc(from: NSPoint(x: r.minX, y: r.minY), to: NSPoint(x: r.minX, y: r.midY), radius: radius)
        p.close()
        return p
    }

    /// Page avec le coin supérieur droit plié.
    private static func pagePath(_ r: NSRect, fold: CGFloat, radius: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.minX, y: r.midY))
        p.appendArc(from: NSPoint(x: r.minX, y: r.maxY), to: NSPoint(x: r.midX, y: r.maxY), radius: radius)
        p.line(to: NSPoint(x: r.maxX - fold, y: r.maxY))
        p.line(to: NSPoint(x: r.maxX, y: r.maxY - fold))
        p.appendArc(from: NSPoint(x: r.maxX, y: r.minY), to: NSPoint(x: r.midX, y: r.minY), radius: radius)
        p.appendArc(from: NSPoint(x: r.minX, y: r.minY), to: NSPoint(x: r.minX, y: r.midY), radius: radius)
        p.close()
        return p
    }

    private static func outlineFolder(_ glyph: String?, _ icons: Theme.Icons) {
        let top = Theme.ns(icons.folder), bottom = Theme.ns(icons.folder2)
        let p = folderPath(NSRect(x: 6, y: 11, width: 52, height: 42), tab: 8, radius: 6)
        NSGradient(starting: bottom.withAlphaComponent(0.30), ending: top.withAlphaComponent(0.22))?.draw(in: p, angle: 90)
        top.setStroke()
        p.lineWidth = 3.5
        p.stroke()
        symbol(glyph, in: NSRect(x: 21, y: 16, width: 22, height: 22), color: top)
    }

    private static func outlineDocument(_ kind: DocKind) {
        let c = Theme.ns(kind.hue).blended(withFraction: 0.35, of: .white) ?? .white
        let p = pagePath(NSRect(x: 13, y: 6, width: 38, height: 52), fold: 12, radius: 5)
        c.withAlphaComponent(0.16).setFill()
        p.fill()
        c.setStroke()
        p.lineWidth = 3
        p.stroke()
        symbol(kind.symbol, in: NSRect(x: 21, y: 15, width: 22, height: 22), color: c)
    }

    private static func paperFolder(_ glyph: String?, _ icons: Theme.Icons) {
        darker(icons.folder2, 0.18).setFill()
        folderPath(NSRect(x: 4, y: 9, width: 56, height: 47), tab: 9, radius: 5).fill()
        Theme.ns(0xFFF8EA).setFill()
        NSBezierPath(roundedRect: NSRect(x: 9, y: 20, width: 46, height: 25), xRadius: 2, yRadius: 2).fill()
        let front = NSBezierPath(roundedRect: NSRect(x: 4, y: 9, width: 56, height: 31), xRadius: 5, yRadius: 5)
        NSGradient(starting: Theme.ns(icons.folder2), ending: Theme.ns(icons.folder))?.draw(in: front, angle: 90)
        symbol(glyph, in: NSRect(x: 21, y: 13, width: 22, height: 22), color: darker(icons.folder2, 0.42))
    }

    private static func paperDocument(_ kind: DocKind, _ icons: Theme.Icons) {
        let c = Theme.ns(kind.hue).blended(withFraction: 0.35, of: shade(icons)) ?? .brown
        let p = pagePath(NSRect(x: 12, y: 5, width: 40, height: 54), fold: 12, radius: 4)
        Theme.ns(0xFFFDF7).setFill()
        p.fill()
        // Bandeau de couleur au bas de la page
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        c.setFill()
        NSRect(x: 12, y: 5, width: 40, height: 14).fill()
        NSGraphicsContext.restoreGraphicsState()
        (Theme.ns(icons.folder2).blended(withFraction: 0.35, of: .lightGray) ?? .gray).setStroke()
        p.lineWidth = 2
        p.stroke()
        symbol(kind.symbol, in: NSRect(x: 21, y: 24, width: 22, height: 22), color: c)
    }
}
