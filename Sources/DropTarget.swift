import AppKit
import SwiftUI

// Gestion du dépôt de fichiers dans la zone de contenu, comme l'Explorateur Windows :
// - même disque = déplacer, autre disque = copier ;
// - ⌥ (Option) force la copie, ⌘ (Commande) force le déplacement ;
// - le curseur affiche « + » pour une copie, et une étiquette « Copier vers… / Déplacer vers… »
//   suit la souris ; la touche peut être pressée ou relâchée pendant le glisser.

struct DragFeedback: Equatable {
    var copy: Bool
    var targetName: String
    var location: CGPoint   // coordonnées de la zone de contenu (origine en haut à gauche)
}

/// État du glisser en cours, séparé du modèle pour ne redessiner que l'étiquette.
@MainActor
final class DragState: ObservableObject {
    @Published var feedback: DragFeedback?
}

extension NSView {
    func firstTableView() -> NSTableView? {
        // La liste de fichiers a plusieurs colonnes ; le volet latéral, une seule. Leur ordre dépend du thème.
        if let t = self as? NSTableView { return t.numberOfColumns > 1 ? t : nil }
        for sub in subviews { if let t = sub.firstTableView() { return t } }
        return nil
    }
}

/// Vue AppKit transparente posée sur la zone de contenu : elle reçoit les dépôts
/// mais laisse passer les clics (hitTest → nil).
final class DropTargetView: NSView {
    weak var model: ExplorerModel?

    private var highlightRect: NSRect? { didSet { if oldValue != highlightRect { needsDisplay = true } } }
    private var cachedSequence = -1
    private var cachedSources: [URL] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("non utilisé") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: Glisser-déposer

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        showFileIcons(sender)
        return update(sender)
    }

    /// Remplace l'aperçu glissé par l'icône de chaque fichier (comme le Finder), empilées sous le pointeur.
    private func showFileIcons(_ sender: NSDraggingInfo) {
        let center = convert(sender.draggingLocation, from: nil)
        let size: CGFloat = 48
        sender.draggingFormation = .pile
        sender.enumerateDraggingItems(options: [], for: self, classes: [NSURL.self],
                                      searchOptions: [.urlReadingFileURLsOnly: true]) { item, index, _ in
            guard let url = item.item as? URL else { return }
            let offset = CGFloat(min(index, 4)) * 3
            let frame = NSRect(x: center.x - size / 2 + offset, y: center.y - size / 2 + offset,
                               width: size, height: size)
            item.setDraggingFrame(frame, contents: NSWorkspace.shared.icon(forFile: url.path))
        }
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { clear() }
    override func draggingEnded(_ sender: NSDraggingInfo) { clear() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clear() }
        guard let model, let e = evaluate(sender) else { return false }
        model.transfer(e.urls, to: e.target, move: !e.copy)
        return true
    }

    private func clear() {
        highlightRect = nil
        model?.drag.feedback = nil
    }

    private func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let model, let e = evaluate(sender) else {
            clear()
            return []
        }
        highlightRect = e.highlight
        let loc = convert(sender.draggingLocation, from: nil)
        let fb = DragFeedback(copy: e.copy, targetName: FileItem.displayName(for: e.target), location: loc)
        if model.drag.feedback != fb { model.drag.feedback = fb }

        let mask = sender.draggingSourceOperationMask
        if e.copy { return mask.contains(.copy) ? .copy : [] }
        if mask.contains(.move) { return .move }
        if mask.contains(.generic) { return .generic }
        return []
    }

    private struct Evaluation {
        var urls: [URL]
        var target: URL
        var copy: Bool
        var highlight: NSRect
    }

    private func sources(_ sender: NSDraggingInfo) -> [URL] {
        if sender.draggingSequenceNumber == cachedSequence { return cachedSources }
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                         options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        cachedSequence = sender.draggingSequenceNumber
        cachedSources = urls.map(\.standardizedFileURL)
        return cachedSources
    }

    /// Dossier visé sous le pointeur (un dossier de la liste, sinon le dossier affiché) et zone à surligner.
    private func target(at windowPoint: NSPoint, model: ExplorerModel) -> (URL, NSRect) {
        let local = convert(windowPoint, from: nil)
        if model.viewMode == .details, let table = window?.contentView?.firstTableView() {
            let p = table.convert(windowPoint, from: nil)
            let row = table.row(at: p)
            // Un alias glissé sur lui-même ne doit pas partir dans le dossier qu'il vise
            if row >= 0, row < model.displayed.count, model.displayed[row].isFolder,
               !cachedSources.contains(model.displayed[row].url.standardizedFileURL) {
                return (model.displayed[row].folderURL, convert(table.rect(ofRow: row), from: table))
            }
        } else if model.viewMode == .icons {
            for (url, frame) in model.iconFrames where frame.contains(local) {
                if let item = model.displayed.first(where: { $0.url == url }), item.isFolder,
                   !cachedSources.contains(item.url.standardizedFileURL) {
                    return (item.folderURL, frame)
                }
            }
        }
        return (model.current, bounds.insetBy(dx: 2, dy: 2))
    }

    private func evaluate(_ sender: NSDraggingInfo) -> Evaluation? {
        guard let model else { return nil }
        let urls = sources(sender)
        guard !urls.isEmpty else { return nil }
        var (target, highlight) = target(at: sender.draggingLocation, model: model)
        target = target.standardizedFileURL

        // Un dossier glissé sur lui-même (ou dans son contenu) : retombe sur le dossier affiché
        if urls.contains(where: { target.path == $0.path || target.path.hasPrefix($0.path + "/") }) {
            target = model.current.standardizedFileURL
            highlight = bounds.insetBy(dx: 2, dy: 2)
            if urls.contains(where: { target.path == $0.path || target.path.hasPrefix($0.path + "/") }) { return nil }
        }

        let flags = NSEvent.modifierFlags
        let mask = sender.draggingSourceOperationMask
        // Quand ⌥ est tenue, macOS réduit l'opération permise à « copie » : on en tient compte aussi
        let optionCopy = flags.contains(.option) || (mask.contains(.copy) && !mask.contains(.move) && !mask.contains(.generic))
        let destVol = FileOps.volumeID(target)
        let sameVolume = urls.allSatisfy { FileOps.volumeID($0)?.isEqual(destVol) ?? false }
        var copy = !sameVolume
        if optionCopy { copy = true } else if flags.contains(.command) { copy = false }

        // Déplacer vers le dossier où les fichiers sont déjà : rien à faire
        if !copy && urls.allSatisfy({ $0.deletingLastPathComponent().path == target.path }) { return nil }
        return Evaluation(urls: urls, target: target, copy: copy, highlight: highlight)
    }

    // MARK: Surlignage de la cible

    override func draw(_ dirtyRect: NSRect) {
        guard let rect = highlightRect else { return }
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
        ThemeStore.shared.theme.nsAccent.withAlphaComponent(0.12).setFill()
        path.fill()
        ThemeStore.shared.theme.nsAccent.setStroke()
        path.lineWidth = 2
        path.stroke()
    }
}

struct FileDropOverlay: NSViewRepresentable {
    let model: ExplorerModel

    func makeNSView(context: Context) -> DropTargetView {
        let v = DropTargetView()
        v.model = model
        return v
    }

    func updateNSView(_ view: DropTargetView, context: Context) {
        view.model = model
        // Vers le Finder ou une autre app, autoriser aussi le déplacement (pas seulement la copie)
        DispatchQueue.main.async {
            view.window?.contentView?.firstTableView()?
                .setDraggingSourceOperationMask([.copy, .move, .generic, .link], forLocal: false)
        }
    }
}

/// Étiquette qui suit le pointeur pendant le glisser, façon Windows.
struct DragBadge: View {
    @Environment(\.theme) private var theme
    @ObservedObject var drag: DragState

    var body: some View {
        if let f = drag.feedback {
            HStack(spacing: 5) {
                Image(systemName: f.copy ? "plus" : "arrow.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(f.copy ? Color.green : theme.accent))
                Text(f.copy ? "Copier vers « \(f.targetName) »" : "Déplacer vers « \(f.targetName) »")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(.regularMaterial))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
            .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
            .fixedSize()
            .offset(x: f.location.x + 18, y: f.location.y + 22)
            .allowsHitTesting(false)
        }
    }
}

struct IconFramesKey: PreferenceKey {
    static let defaultValue: [URL: CGRect] = [:]
    static func reduce(value: inout [URL: CGRect], nextValue: () -> [URL: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}
