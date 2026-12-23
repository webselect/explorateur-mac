import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import DiskArbitration
import IOKit

// MARK: - Élément de fichier

struct FileItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let isFolder: Bool      // dossier navigable (les paquets .app sont traités comme des fichiers)
    let isPackage: Bool
    /// Dossier visé quand l'élément est un alias ou un lien symbolique vers un dossier (ex. Dropbox, Google Drive).
    /// On y navigue dans l'app ; copier, renommer ou supprimer agit toujours sur l'alias lui-même.
    let target: URL?
    /// Dossier où aller quand on ouvre l'élément.
    var folderURL: URL { target ?? url }
    let size: Int64         // -1 pour les dossiers
    let modified: Date
    let created: Date?
    let kind: String
    var id: URL { url }

    static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .fileSizeKey,
        .contentModificationDateKey, .creationDateKey,
        .isAliasFileKey, .isSymbolicLinkKey,
    ]
    private static let keySet = Set(resourceKeys)
    private static let folderKind = String(localized: "Dossier de fichiers")
    private static let fileKind = String(localized: "Fichier")

    /// Description du type par extension : la demander à macOS pour chaque fichier est lent.
    private final class KindCache: @unchecked Sendable {
        private let lock = NSLock()
        private var kinds: [String: String] = [:]
        func kind(_ ext: String, _ load: () -> String) -> String {
            lock.lock(); defer { lock.unlock() }
            if let k = kinds[ext] { return k }
            let k = load()
            kinds[ext] = k
            return k
        }
    }
    private static let kindCache = KindCache()

    private static func describe(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey]))?.localizedTypeDescription ?? fileKind
    }

    /// `listed` : la même URL telle que macOS l'a énumérée, avec ses attributs déjà lus.
    init?(url: URL, listed: URL? = nil) {
        guard let v = try? (listed ?? url).resourceValues(forKeys: Self.keySet) else { return nil }
        self.url = url
        name = url.lastPathComponent
        var isDir = v.isDirectory ?? false
        var isPkg = v.isPackage ?? false
        var target: URL?
        if v.isAliasFile == true || v.isSymbolicLink == true, let t = Self.folderTarget(of: url) {
            target = t.url
            isDir = true
            isPkg = t.isPackage
        }
        self.target = target
        isPackage = isPkg
        isFolder = isDir && !isPkg
        size = isDir ? -1 : Int64(v.fileSize ?? 0)
        modified = v.contentModificationDate ?? .distantPast
        created = v.creationDate
        if isFolder && target == nil {
            kind = Self.folderKind
        } else if isDir || url.pathExtension.isEmpty || v.isAliasFile == true || v.isSymbolicLink == true {
            kind = Self.describe(url)   // le type ne dépend pas seulement de l'extension
        } else {
            kind = Self.kindCache.kind(url.pathExtension.lowercased()) { Self.describe(url) }
        }
    }

    /// Cible d'un alias ou d'un lien symbolique, si c'est un dossier. Sans fenêtre ni montage de disque réseau,
    /// pour qu'un alias vers un disque absent ne bloque pas l'affichage.
    static func folderTarget(of url: URL) -> (url: URL, isPackage: Bool)? {
        guard let t = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]),
              let tv = try? t.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
              tv.isDirectory == true else { return nil }
        return (t.standardizedFileURL, tv.isPackage ?? false)
    }

    static func displayName(for url: URL) -> String {
        if url.path == "/" {
            return (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]).volumeLocalizedName) ?? "Macintosh HD"
        }
        if url.deletingLastPathComponent().standardizedFileURL.path == cloudStorage.path {
            return cloudService(url.lastPathComponent).name
        }
        return FileManager.default.displayName(atPath: url.path)
    }

    /// Dossier où macOS range un dossier par service en ligne (Dropbox, Google Drive, OneDrive…).
    static let cloudStorage = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/CloudStorage", isDirectory: true).standardizedFileURL

    /// « GoogleDrive-compte » → (« Google Drive », « compte ») ; « Dropbox » → (« Dropbox », nil).
    static func cloudService(_ folder: String) -> (name: String, account: String?) {
        let names = ["GoogleDrive": "Google Drive", "iCloudDrive": "iCloud Drive"]
        guard let dash = folder.firstIndex(of: "-") else { return (names[folder] ?? folder, nil) }
        let provider = String(folder[..<dash])
        return (names[provider] ?? provider, String(folder[folder.index(after: dash)...]))
    }
}

enum SortKey: String, CaseIterable, Identifiable {
    case name, modified, kind, size
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: String(localized: "Nom")
        case .modified: String(localized: "Date de modification")
        case .kind: String(localized: "Type")
        case .size: String(localized: "Taille")
        }
    }
}

enum ViewMode: String { case details, icons }

final class CancelFlag: @unchecked Sendable { var cancelled = false }

// MARK: - Presse-papiers partagé entre les fenêtres

@MainActor
final class FileClipboard: ObservableObject {
    static let shared = FileClipboard()
    @Published private(set) var cutURLs: Set<URL> = []
    private var cutChangeCount = -1

    func set(_ urls: [URL], cut: Bool) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls.map { $0 as NSURL })
        cutURLs = cut ? Set(urls) : []
        cutChangeCount = pb.changeCount
    }

    func read() -> (urls: [URL], isCut: Bool) {
        let pb = NSPasteboard.general
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let isCut = pb.changeCount == cutChangeCount && !cutURLs.isEmpty
        return (urls, isCut)
    }

    func clearCut() { cutURLs = [] }

    var hasFiles: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }
}

// MARK: - Opérations sur les fichiers (hors thread principal)

enum FileOps {
    static func uniqueDestination(for name: String, in dir: URL, isDirectory: Bool, copySuffix: Bool) -> URL {
        let fm = FileManager.default
        let first = dir.appendingPathComponent(name)
        if !copySuffix && !fm.fileExists(atPath: first.path) { return first }
        let ns = name as NSString
        let ext = isDirectory ? "" : ns.pathExtension
        let base = ext.isEmpty ? name : ns.deletingPathExtension
        let stem = copySuffix ? String(localized: "\(base) - Copie") : base
        var i = copySuffix ? 1 : 2
        while true {
            var candidate = i == 1 ? stem : "\(stem) (\(i))"
            if !ext.isEmpty { candidate += ".\(ext)" }
            let url = dir.appendingPathComponent(candidate)
            if !fm.fileExists(atPath: url.path) { return url }
            i += 1
        }
    }

    static func load(_ dir: URL, showHidden: Bool) -> ([FileItem], String?) {
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: FileItem.resourceKeys,
                options: showHidden ? [] : [.skipsHiddenFiles])
            // URL rebâties depuis le dossier affiché : même forme que celles qu'on crée
            // (pas de « / » final, pas de /private devant /tmp), pour retrouver un élément créé ou collé
            return (urls.compactMap { FileItem(url: dir.appendingPathComponent($0.lastPathComponent, isDirectory: false), listed: $0) }, nil)
        } catch {
            let ns = error as NSError
            if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoPermissionError {
                return ([], String(localized: "Vous n'avez pas l'autorisation d'accéder à ce dossier."))
            }
            return ([], error.localizedDescription)
        }
    }

    static func search(_ root: URL, query: String, showHidden: Bool, flag: CancelFlag) -> [FileItem] {
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !showHidden { options.insert(.skipsHiddenFiles) }
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [], options: options, errorHandler: { _, _ in true }) else { return [] }
        var results: [FileItem] = []
        while let u = e.nextObject() as? URL {
            if flag.cancelled { return [] }
            if u.lastPathComponent.localizedCaseInsensitiveContains(query), let item = FileItem(url: u) {
                results.append(item)
                if results.count >= 3000 { break }
            }
        }
        return results
    }

    static func folderStats(_ root: URL, flag: CancelFlag) -> (bytes: Int64, files: Int, folders: Int) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return (0, 0, 0) }
        var bytes: Int64 = 0, files = 0, folders = 0
        while let u = e.nextObject() as? URL {
            if flag.cancelled { break }
            let v = try? u.resourceValues(forKeys: Set(keys))
            if v?.isDirectory == true { folders += 1 } else {
                files += 1
                bytes += Int64(v?.fileSize ?? v?.totalFileAllocatedSize ?? 0)
            }
        }
        return (bytes, files, folders)
    }

    static func volumeID(_ url: URL) -> NSObject? {
        (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }
}

// MARK: - Modèle d'une fenêtre d'explorateur

@MainActor
final class ExplorerModel: ObservableObject {
    @Published private(set) var current: URL
    @Published private(set) var items: [FileItem] = []
    @Published private(set) var displayed: [FileItem] = []
    @Published var selection = Set<URL>()
    @Published private(set) var backStack: [URL] = []
    @Published private(set) var forwardStack: [URL] = []
    @Published var showHidden = UserDefaults.standard.bool(forKey: "showHidden") {
        didSet { UserDefaults.standard.set(showHidden, forKey: "showHidden"); reload() }
    }
    @Published var viewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "viewMode") ?? "") ?? .details {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "viewMode") }
    }
    @Published var sortOrder: [KeyPathComparator<FileItem>] = [KeyPathComparator(\FileItem.name)] {
        didSet { updateDisplayed() }
    }
    @Published var searchText = "" {
        didSet { if searchText != oldValue { cancelSearch(); updateDisplayed() } }
    }
    @Published private(set) var searchResults: [FileItem]? { didSet { updateDisplayed() } }
    @Published private(set) var isSearching = false
    @Published private(set) var loadError: String?
    @Published var alertMessage: String?
    @Published var renaming: FileItem?
    @Published var properties: FileItem?
    @Published var editingAddress = false
    @Published var searchFocusRequest = 0

    private var loadGeneration = 0
    private var searchFlag: CancelFlag?
    private var watcher: DispatchSourceFileSystemObject?
    private var pendingReload: Task<Void, Never>?
    private var anchor: URL?
    let drag = DragState()
    var iconFrames: [URL: CGRect] = [:]

    private var unmountObserver: NSObjectProtocol?

    init(start: URL) {
        current = start.standardizedFileURL
        reload()
        startWatching()
        // Disque éjecté pendant qu'on l'affiche : revenir au dossier personnel
        unmountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let vol = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            Task { @MainActor in self?.volumeWillUnmount(vol.standardizedFileURL) }
        }
    }

    private func volumeWillUnmount(_ vol: URL) {
        let path = current.path
        guard vol.path != "/", path == vol.path || path.hasPrefix(vol.path + "/") else { return }
        stopWatching()
        navigate(to: FileManager.default.homeDirectoryForCurrentUser)
    }

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }
    var canGoUp: Bool { current.path != "/" }
    var isSearchMode: Bool { searchResults != nil }

    // MARK: Navigation

    func navigate(to url: URL, select: URL? = nil) {
        let url = url.standardizedFileURL
        guard url != current else { reload(); return }
        backStack.append(current)
        forwardStack.removeAll()
        setCurrent(url, select: select)
    }

    func goBack() {
        guard let prev = backStack.popLast() else { return }
        forwardStack.append(current)
        setCurrent(prev, select: current)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(current)
        setCurrent(next, select: nil)
    }

    func goUp() {
        guard canGoUp else { return }
        navigate(to: current.deletingLastPathComponent(), select: current)
    }

    private func setCurrent(_ url: URL, select: URL?) {
        current = url
        editingAddress = false
        if !searchText.isEmpty { searchText = "" }
        selection = []
        items = []
        displayed = []
        reload(select: select.map { [$0] })
        startWatching()
    }

    func goToPath(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if ["cmd", "terminal", "powershell"].contains(s.lowercased()) { openTerminal(at: current); return }
        if s.hasPrefix("file://"), let u = URL(string: s) { s = u.path }
        s = (s as NSString).expandingTildeInPath
        let url = s.hasPrefix("/") ? URL(fileURLWithPath: s) : current.appendingPathComponent(s)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            alertMessage = String(localized: "Impossible de trouver « \(raw) ». Vérifiez l'orthographe et réessayez.")
            return
        }
        if let item = FileItem(url: url) {
            if item.isFolder { navigate(to: item.folderURL) } else { NSWorkspace.shared.open(url) }
        } else if isDir.boolValue {
            navigate(to: url)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Chargement

    func reload(select: Set<URL>? = nil, completion: (() -> Void)? = nil) {
        loadGeneration += 1
        let gen = loadGeneration
        let dir = current
        let hidden = showHidden
        Task { [weak self] in
            let (loaded, error) = await Task.detached(priority: .userInitiated) {
                FileOps.load(dir, showHidden: hidden)
            }.value
            guard let self, gen == self.loadGeneration else { return }
            // Rien de changé (ex. fichier temporaire créé puis retiré) : on évite de tout redessiner
            let changed = loaded != self.items
            if changed { self.items = loaded }
            if error != self.loadError { self.loadError = error }
            let valid = Set(loaded.map(\.url))
            if let select { self.selection = select.intersection(valid) }
            else if !self.isSearchMode, !self.selection.isSubset(of: valid) { self.selection.formIntersection(valid) }
            if changed { self.updateDisplayed() }
            completion?()
        }
    }

    private func scheduleReload() {
        pendingReload?.cancel()
        pendingReload = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.reload()
        }
    }

    func startWatching() {
        stopWatching()
        let fd = Darwin.open(current.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self] in
            Task { @MainActor in self?.scheduleReload() }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    func stopWatching() {
        watcher?.cancel()
        watcher = nil
        searchFlag?.cancelled = true
    }

    func windowClosed() {
        stopWatching()
        if let unmountObserver { NSWorkspace.shared.notificationCenter.removeObserver(unmountObserver) }
        unmountObserver = nil
    }

    // MARK: Tri et affichage

    var sortKey: SortKey {
        guard let kp = sortOrder.first?.keyPath else { return .name }
        if kp == \FileItem.modified as PartialKeyPath<FileItem> { return .modified }
        if kp == \FileItem.kind as PartialKeyPath<FileItem> { return .kind }
        if kp == \FileItem.size as PartialKeyPath<FileItem> { return .size }
        return .name
    }

    var sortAscending: Bool { (sortOrder.first?.order ?? .forward) == .forward }

    func setSort(_ key: SortKey, ascending: Bool) {
        let o: SortOrder = ascending ? .forward : .reverse
        switch key {
        case .name: sortOrder = [KeyPathComparator(\FileItem.name, order: o)]
        case .modified: sortOrder = [KeyPathComparator(\FileItem.modified, order: o)]
        case .kind: sortOrder = [KeyPathComparator(\FileItem.kind, order: o)]
        case .size: sortOrder = [KeyPathComparator(\FileItem.size, order: o)]
        }
    }

    private func updateDisplayed() {
        var base = searchResults ?? items
        if searchResults == nil && !searchText.isEmpty {
            base = base.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
        let key = sortKey, asc = sortAscending
        displayed = base.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            let r: ComparisonResult
            switch key {
            case .name: r = a.name.localizedStandardCompare(b.name)
            case .kind: r = a.kind.localizedStandardCompare(b.kind)
            case .modified: r = a.modified == b.modified ? .orderedSame : (a.modified < b.modified ? .orderedAscending : .orderedDescending)
            case .size: r = a.size == b.size ? .orderedSame : (a.size < b.size ? .orderedAscending : .orderedDescending)
            }
            if r == .orderedSame { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return asc ? r == .orderedAscending : r == .orderedDescending
        }
    }

    // MARK: Recherche

    func runRecursiveSearch() {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searchFlag?.cancelled = true
        let flag = CancelFlag()
        searchFlag = flag
        isSearching = true
        let root = current, hidden = showHidden
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                FileOps.search(root, query: q, showHidden: hidden, flag: flag)
            }.value
            guard let self, !flag.cancelled else { return }
            self.selection = []
            self.searchResults = found
            self.isSearching = false
        }
    }

    private func cancelSearch() {
        searchFlag?.cancelled = true
        searchFlag = nil
        isSearching = false
        if searchResults != nil { searchResults = nil }
    }

    // MARK: Sélection

    var selectedURLs: [URL] { selection.isEmpty ? [] : displayed.lazy.map(\.url).filter { self.selection.contains($0) } }
    var selectedItems: [FileItem] { selection.isEmpty ? [] : displayed.filter { selection.contains($0.url) } }

    func items(for urls: Set<URL>) -> [FileItem] { displayed.filter { urls.contains($0.url) } }

    func selectAll() { selection = Set(displayed.map(\.url)) }

    /// Retire le focus d'un champ texte (recherche, adresse) pour que les raccourcis visent les fichiers.
    func releaseTextFocus() {
        if let win = NSApp.keyWindow, win.firstResponder is NSTextView { win.makeFirstResponder(nil) }
    }

    func click(_ item: FileItem, modifiers: NSEvent.ModifierFlags) {
        releaseTextFocus()
        if modifiers.contains(.command) {
            if selection.contains(item.url) { selection.remove(item.url) } else { selection.insert(item.url) }
            anchor = item.url
        } else if modifiers.contains(.shift), let anchor,
                  let a = displayed.firstIndex(where: { $0.url == anchor }),
                  let b = displayed.firstIndex(where: { $0.url == item.url }) {
            selection = Set(displayed[min(a, b)...max(a, b)].map(\.url))
        } else {
            selection = [item.url]
            anchor = item.url
        }
    }

    // MARK: Ouverture

    func openItem(_ item: FileItem) {
        if item.isFolder { navigate(to: item.folderURL) } else { NSWorkspace.shared.open(item.url) }
    }

    func open(_ urls: Set<URL>) {
        let list = items(for: urls)
        if list.count == 1, let only = list.first { openItem(only); return }
        for it in list {
            if it.isFolder { AppDelegate.shared.openWindow(at: it.folderURL) } else { NSWorkspace.shared.open(it.url) }
        }
    }

    func openInNewWindow(_ url: URL) { AppDelegate.shared.openWindow(at: url) }

    func openInNewTab(_ url: URL) {
        AppDelegate.shared.openWindow(at: url, tabbedWith: NSApp.keyWindow)
    }

    func open(_ url: URL, with app: URL) {
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func chooseAppAndOpen(_ url: URL) {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choisir une application")
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let app = panel.url { open(url, with: app) }
    }

    func openTerminal(at dir: URL, app: TerminalApp? = nil) {
        guard let term = app ?? TerminalApp.installed.first else { return }
        NSWorkspace.shared.open([dir], withApplicationAt: term.url, configuration: NSWorkspace.OpenConfiguration())
    }

    func showInFinder(_ urls: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(urls) }

    // MARK: Presse-papiers

    func copy(_ urls: [URL], cut: Bool) {
        guard !urls.isEmpty else { return }
        FileClipboard.shared.set(urls, cut: cut)
    }

    func paste(into dir: URL? = nil) {
        let (urls, isCut) = FileClipboard.shared.read()
        guard !urls.isEmpty else { return }
        transfer(urls, to: dir ?? current, move: isCut)
        if isCut { FileClipboard.shared.clearCut() }
    }

    func copyPaths(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
        FileClipboard.shared.clearCut()
    }

    /// Copie ou déplacement avec fenêtre d'avancement (si ça dure) et question en cas de conflit de nom.
    func transfer(_ sources: [URL], to dest: URL, move: Bool) {
        let job = TransferJob(sources: sources, dest: dest, move: move)
        let counters = job.counters
        job.begin()
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                FileOps.transfer(sources, to: dest, move: move, counters: counters, ask: ConflictPrompt.askFromWorker)
            }.value
            job.end()
            guard let self else { return }
            self.reload(select: dest.standardizedFileURL == self.current ? Set(result.created) : nil)
            if !result.errors.isEmpty { self.alertMessage = result.errors.joined(separator: "\n") }
        }
    }

    /// Dépôt de fichiers glissés (depuis une autre fenêtre, le Finder…) dans `dir` (par défaut le dossier courant).
    func handleDrop(_ providers: [NSItemProvider], into dir: URL? = nil) -> Bool {
        final class Box: @unchecked Sendable { var urls: [URL] = []; let lock = NSLock() }
        let box = Box()
        let group = DispatchGroup()
        let fileURLType = UTType.fileURL.identifier
        for p in providers where p.hasItemConformingToTypeIdentifier(fileURLType) {
            group.enter()
            p.loadDataRepresentation(forTypeIdentifier: fileURLType) { data, _ in
                if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                    box.lock.lock(); box.urls.append(url); box.lock.unlock()
                }
                group.leave()
            }
        }
        let optionDown = NSEvent.modifierFlags.contains(.option)
        group.notify(queue: .main) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.drop(box.urls, into: dir ?? self.current, forceCopy: optionDown)
            }
        }
        return true
    }

    /// Comme sous Windows : même disque = déplacer, autre disque = copier (⌥ force la copie).
    func drop(_ urls: [URL], into dir: URL, forceCopy: Bool = false) {
        guard !urls.isEmpty else { return }
        let destVol = FileOps.volumeID(dir)
        let sameVolume = urls.allSatisfy { FileOps.volumeID($0)?.isEqual(destVol) ?? false }
        transfer(urls, to: dir, move: sameVolume && !forceCopy)
    }

    /// Fournisseur de glisser pour un fichier : URL de fichier, comprise par le Finder et par nos fenêtres.
    nonisolated static func dragProvider(for url: URL) -> NSItemProvider {
        let p = NSItemProvider(object: url as NSURL)
        p.suggestedName = url.lastPathComponent
        return p
    }

    // MARK: Création, renommage, suppression

    func newFolder() {
        let dest = FileOps.uniqueDestination(for: "Nouveau dossier", in: current, isDirectory: true, copySuffix: false)
        do {
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
            reload(select: [dest]) { [weak self] in
                self?.renaming = self?.items.first { $0.url == dest }
            }
        } catch { alertMessage = error.localizedDescription }
    }

    func newTextFile() { newFile(.text) }

    /// Crée un fichier du type choisi puis ouvre aussitôt le renommage (comme sous Windows).
    func newFile(_ kind: NewFileKind, in dir: URL? = nil) {
        let dir = dir ?? current
        let dest = FileOps.uniqueDestination(for: kind.defaultName, in: dir, isDirectory: false, copySuffix: false)
        let attrs: [FileAttributeKey: Any]? = kind.executable ? [.posixPermissions: 0o755] : nil
        guard FileManager.default.createFile(atPath: dest.path, contents: Data(kind.contents.utf8), attributes: attrs) else {
            alertMessage = String(localized: "Impossible de créer le fichier ici.")
            return
        }
        guard dir.standardizedFileURL == current else { return }
        reload(select: [dest]) { [weak self] in
            self?.renaming = self?.items.first { $0.url == dest }
        }
    }

    func beginRename(_ urls: [URL]) {
        guard urls.count == 1, let item = items(for: Set(urls)).first else { return }
        renaming = item
    }

    func rename(_ item: FileItem, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != item.name else { return }
        if name.contains("/") || name.contains(":") {
            alertMessage = String(localized: "Un nom de fichier ne peut pas contenir les caractères / ou :")
            return
        }
        let fm = FileManager.default
        let dest = item.url.deletingLastPathComponent().appendingPathComponent(name)
        do {
            if name.lowercased() == item.name.lowercased() {
                // Changement de casse seulement : passer par un nom temporaire
                let tmp = item.url.deletingLastPathComponent().appendingPathComponent(".renommage-\(UUID().uuidString)")
                try fm.moveItem(at: item.url, to: tmp)
                do { try fm.moveItem(at: tmp, to: dest) } catch {
                    try? fm.moveItem(at: tmp, to: item.url)   // ne pas laisser l'élément sous un nom caché
                    throw error
                }
            } else {
                if fm.fileExists(atPath: dest.path) {
                    alertMessage = String(localized: "Il existe déjà un élément nommé « \(name) » à cet emplacement.")
                    return
                }
                try fm.moveItem(at: item.url, to: dest)
            }
            reload(select: [dest])
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.recycle(urls) { [weak self] _, error in
            Task { @MainActor in
                if let error { self?.alertMessage = error.localizedDescription }
                self?.reload()
            }
        }
    }

    func compress(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let base = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : String(localized: "Archive")
        let dir = current
        let dest = FileOps.uniqueDestination(for: base + ".zip", in: dir, isDirectory: false, copySuffix: false)
        // « ./ » devant chaque nom : un fichier nommé « -TT… » serait sinon pris pour une option de zip,
        // ce qui permettrait à un fichier piégé de lancer une commande. Les résultats de recherche gardent leur sous-dossier.
        let root = dir.path == "/" ? "/" : dir.path + "/"
        let names = urls.map { "./" + ($0.path.hasPrefix(root) ? String($0.path.dropFirst(root.count)) : $0.lastPathComponent) }
        Task { [weak self] in
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                p.currentDirectoryURL = dir
                p.arguments = ["-r", "-y", "-q", dest.path] + names
                do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 } catch { return false }
            }.value
            guard let self else { return }
            if ok { self.reload(select: [dest]) } else { self.alertMessage = String(localized: "La compression a échoué.") }
        }
    }

    func showProperties(_ url: URL) {
        properties = FileItem(url: url)
    }
}

// MARK: - Emplacements de la barre latérale

struct Place: Identifiable, Hashable {
    let url: URL
    let name: String
    let symbol: String
    let tint: Color
    var ejectable = false
    var id: URL { url }
}

/// Volumes d'un même disque physique : un seul bouton « Éjecter » pour tout le disque.
struct VolumeGroup: Identifiable {
    let id: String          // disque physique (ex. « disk7 ») ou chemin du volume s'il n'en a pas (réseau)
    var volumes: [Place]
    var ejectable: Bool { volumes.contains { $0.ejectable } }
    var isPhysicalDisk: Bool { id.hasPrefix("disk") }

    var ejectHelp: String {
        if volumes.count == 1 { return String(localized: "Éjecter « \(volumes[0].name) »") }
        let names = volumes.map { "« \($0.name) »" }.joined(separator: ", ")
        return String(localized: "Éjecter le disque (\(volumes.count) volumes : \(names))")
    }
}

@MainActor
final class Places: ObservableObject {
    static let shared = Places()
    @Published private(set) var volumeGroups: [VolumeGroup] = []
    @Published private(set) var ejecting: Set<String> = []
    /// Dossiers des services en ligne (iCloud Drive, Dropbox, Google Drive, OneDrive…).
    @Published private(set) var cloud: [Place] = []
    /// Accès rapide : emplacements par défaut et dossiers épinglés, dans l'ordre choisi.
    @Published private(set) var quickAccess: [Place] = []
    /// Chemins de l'accès rapide, mémorisés (les dossiers absents, ex. sur un disque débranché, restent gardés).
    private var pinnedPaths: [String] = []
    private var defaultQuick: [Place] = []
    private static let quickAccessKey = "quickAccess"
    private let daSession = DASessionCreate(kCFAllocatorDefault)

    private init() {
        let fm = FileManager.default
        func dir(_ d: FileManager.SearchPathDirectory) -> URL { fm.urls(for: d, in: .userDomainMask)[0] }
        func place(_ url: URL, _ symbol: String, _ tint: Color) -> Place {
            Place(url: url.standardizedFileURL, name: FileItem.displayName(for: url), symbol: symbol, tint: tint)
        }
        defaultQuick = [
            place(dir(.desktopDirectory), "menubar.dock.rectangle", .teal),
            place(dir(.downloadsDirectory), "arrow.down.circle.fill", .green),
            place(dir(.documentDirectory), "doc.text.fill", .blue),
            place(dir(.picturesDirectory), "photo.fill", .cyan),
            place(dir(.musicDirectory), "music.note", .orange),
            place(dir(.moviesDirectory), "film.fill", .purple),
            place(fm.homeDirectoryForCurrentUser, "house.fill", .yellow),
            place(URL(fileURLWithPath: "/Applications"), "square.grid.3x3.fill", .indigo),
        ]
        pinnedPaths = UserDefaults.standard.stringArray(forKey: Self.quickAccessKey) ?? defaultQuick.map(\.url.path)
        rebuildQuickAccess()
        refreshVolumes()
        refreshCloud()
        // Un service ajouté ou retiré pendant que l'app tourne : la liste suit au retour dans l'app
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshCloud(); self?.rebuildQuickAccess() }
        }
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshVolumes() }
            }
        }
    }

    // MARK: Accès rapide

    private func rebuildQuickAccess() {
        let fm = FileManager.default
        let list = pinnedPaths.compactMap { path -> Place? in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
            let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            if let d = defaultQuick.first(where: { $0.url == url }) { return d }
            if let c = cloud.first(where: { $0.url == url }) { return c }
            let volume = volumeGroups.lazy.flatMap(\.volumes).first { $0.url == url }
            return Place(url: url, name: volume?.name ?? FileItem.displayName(for: url),
                         symbol: volume == nil ? "folder.fill" : "internaldrive.fill", tint: volume == nil ? .blue : .gray)
        }
        if list != quickAccess { quickAccess = list }
    }

    private func saveQuickAccess() {
        UserDefaults.standard.set(pinnedPaths, forKey: Self.quickAccessKey)
        rebuildQuickAccess()
    }

    private static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    func isPinned(_ url: URL) -> Bool { pinnedPaths.contains(Self.key(url)) }

    func pin(_ urls: [URL]) {
        for u in urls where !isPinned(u) { pinnedPaths.append(Self.key(u)) }
        saveQuickAccess()
    }

    func unpin(_ url: URL) {
        pinnedPaths.removeAll { $0 == Self.key(url) }
        saveQuickAccess()
    }

    /// Monte (-1) ou descend (+1) un emplacement parmi ceux qui sont affichés.
    func move(_ url: URL, by offset: Int) {
        let shown = quickAccess.map { Self.key($0.url) }
        guard let i = shown.firstIndex(of: Self.key(url)), shown.indices.contains(i + offset),
              let from = pinnedPaths.firstIndex(of: shown[i]),
              let to = pinnedPaths.firstIndex(of: shown[i + offset]) else { return }
        pinnedPaths.swapAt(from, to)
        saveQuickAccess()
    }

    func canMove(_ url: URL, by offset: Int) -> Bool {
        guard let i = quickAccess.firstIndex(where: { $0.url == url.standardizedFileURL }) else { return false }
        return quickAccess.indices.contains(i + offset)
    }

    var isDefaultQuickAccess: Bool { pinnedPaths == defaultQuick.map(\.url.path) }

    func resetQuickAccess() {
        pinnedPaths = defaultQuick.map(\.url.path)
        saveQuickAccess()
    }

    func refreshVolumes() {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeIsRemovableKey, .volumeIsEjectableKey,
                                      .volumeIsInternalKey, .volumeIsRootFileSystemKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var groups: [VolumeGroup] = []
        for u in urls {
            let v = try? u.resourceValues(forKeys: Set(keys))
            let isRoot = v?.volumeIsRootFileSystem ?? (u.path == "/")
            let ejectable = !isRoot && ((v?.volumeIsEjectable ?? false) || (v?.volumeIsRemovable ?? false) || !(v?.volumeIsInternal ?? true))
            let place = Place(url: u.standardizedFileURL, name: v?.volumeLocalizedName ?? u.lastPathComponent,
                              symbol: ejectable ? "externaldrive.fill" : "internaldrive.fill", tint: .gray, ejectable: ejectable)
            let key = daSession.flatMap { Self.physicalDisk(of: u, session: $0) } ?? u.path
            if let i = groups.firstIndex(where: { $0.id == key }) {
                groups[i].volumes.append(place)
            } else {
                groups.append(VolumeGroup(id: key, volumes: [place]))
            }
        }
        volumeGroups = groups
        ejecting = ejecting.filter { id in groups.contains { $0.id == id } }
        rebuildQuickAccess()
    }

    /// Les services en ligne de macOS ont chacun un dossier dans ~/Library/CloudStorage
    /// (« Dropbox », « GoogleDrive-compte », « OneDrive-Personal »…) ; iCloud Drive a le sien à part.
    func refreshCloud() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var list: [Place] = []
        let icloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if fm.fileExists(atPath: icloud.path) {
            list.append(Place(url: icloud.standardizedFileURL, name: FileItem.displayName(for: icloud), symbol: "icloud.fill", tint: .blue))
        }
        let storage = FileItem.cloudStorage
        let dirs = ((try? fm.contentsOfDirectory(at: storage, includingPropertiesForKeys: [.isDirectoryKey, .isWritableKey],
                                                  options: [.skipsHiddenFiles])) ?? [])
            .filter { u in
                let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isWritableKey])
                // Les anciennes copies d'iCloud Drive laissées par macOS sont en lecture seule : on les ignore
                return v?.isDirectory == true && !(u.lastPathComponent.hasPrefix("iCloudDrive-") && v?.isWritable == false)
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let parts = dirs.map { u -> (url: URL, provider: String, account: String?) in
            let s = FileItem.cloudService(u.lastPathComponent)
            return (u, s.name, s.account)
        }
        for p in parts {
            var name = p.provider
            // Plusieurs comptes du même service : on précise lequel
            if let account = p.account, parts.filter({ $0.provider == p.provider }).count > 1 { name += " (\(account))" }
            list.append(Place(url: p.url.standardizedFileURL, name: name, symbol: "cloud.fill", tint: .blue))
        }
        if list != cloud { cloud = list; rebuildQuickAccess() }
    }

    func group(containing url: URL) -> VolumeGroup? {
        volumeGroups.first { $0.volumes.contains { $0.url == url } }
    }

    /// Disque physique (ex. « disk7 ») qui porte un volume : on remonte l'arbre IOKit jusqu'au média
    /// « entier » le plus haut, ce qui regroupe aussi les volumes APFS avec les autres partitions du disque.
    nonisolated static func physicalDisk(of volume: URL, session: DASession) -> String? {
        guard let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, volume as CFURL) else { return nil }
        var entry = DADiskCopyIOMedia(disk)
        guard entry != 0 else { return nil }
        var best: String?
        while entry != 0 {
            if IOObjectConformsTo(entry, "IOMedia") != 0,
               let whole = IORegistryEntryCreateCFProperty(entry, "Whole" as CFString, kCFAllocatorDefault, 0)?
                   .takeRetainedValue() as? Bool, whole,
               let bsd = IORegistryEntryCreateCFProperty(entry, "BSD Name" as CFString, kCFAllocatorDefault, 0)?
                   .takeRetainedValue() as? String {
                best = bsd
            }
            var parent: io_registry_entry_t = 0
            let kr = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            entry = kr == KERN_SUCCESS ? parent : 0
        }
        return best
    }

    /// Éjecte tout le disque physique (tous ses volumes), comme le Finder.
    func eject(_ group: VolumeGroup) {
        guard group.ejectable, !ejecting.contains(group.id) else { return }
        ejecting.insert(group.id)
        let id = group.id, volumes = group.volumes
        Task { [weak self] in
            let failure: String? = await Task.detached(priority: .userInitiated) { () -> String? in
                if id.hasPrefix("disk") {
                    let p = Process()
                    let pipe = Pipe()
                    p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
                    p.arguments = ["eject", id]
                    p.standardOutput = pipe
                    p.standardError = pipe
                    do { try p.run() } catch { return error.localizedDescription }
                    let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    p.waitUntilExit()
                    return p.terminationStatus == 0 ? nil : out.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                for v in volumes {
                    do { try NSWorkspace.shared.unmountAndEjectDevice(at: v.url) } catch { return error.localizedDescription }
                }
                return nil
            }.value
            guard let self else { return }
            self.ejecting.remove(id)
            self.refreshVolumes()
            if let failure {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = volumes.count > 1
                    ? String(localized: "Impossible d'éjecter le disque (\(volumes.map(\.name).joined(separator: ", ")))")
                    : String(localized: "Impossible d'éjecter « \(volumes.first?.name ?? id) »")
                alert.informativeText = String(localized: "Un fichier ou une application l'utilise peut-être encore. Fermez-les puis réessayez.\n\n\(failure)")
                alert.runModal()
            }
        }
    }
}

// MARK: - Nouveaux fichiers et terminaux

enum NewFileKind: CaseIterable, Identifiable {
    case text, markdown, shell, empty
    var id: Self { self }

    var title: String {
        switch self {
        case .text: String(localized: "Document texte")
        case .markdown: String(localized: "Document Markdown")
        case .shell: String(localized: "Script shell")
        case .empty: String(localized: "Fichier vide")
        }
    }
    var symbol: String {
        switch self {
        case .text: "doc.text"
        case .markdown: "text.badge.star"
        case .shell: "terminal"
        case .empty: "doc"
        }
    }
    var defaultName: String {
        switch self {
        case .text: String(localized: "Nouveau document texte.txt")
        case .markdown: String(localized: "Nouveau document.md")
        case .shell: "nouveau-script.sh"
        case .empty: String(localized: "Nouveau fichier")
        }
    }
    var contents: String { self == .shell ? "#!/bin/zsh\n\n" : "" }
    var executable: Bool { self == .shell }
}

/// Terminaux installés, le Terminal d'Apple en premier.
struct TerminalApp: Identifiable, Hashable {
    let name: String
    let url: URL
    var id: URL { url }

    private static let bundleIDs = [
        "com.apple.Terminal", "com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty", "co.zeit.hyper",
    ]

    @MainActor static let installed: [TerminalApp] = bundleIDs.compactMap { id in
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return TerminalApp(name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), url: url)
    }
}

// MARK: - Utilitaires

enum Fmt {
    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()
    static func date(_ d: Date?) -> String {
        guard let d, d != .distantPast else { return "" }
        return dateFormatter.string(from: d)
    }
    static func size(_ bytes: Int64) -> String {
        bytes < 0 ? "" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

@MainActor
enum IconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 5000
        return c
    }()
    private struct ThemeKey: Hashable { let icon: ThemeIcon; let icons: Theme.Icons }
    private static var drawn: [ThemeKey: NSImage] = [:]
    static func icon(for url: URL, theme: Theme) -> NSImage {
        let key = "\(theme.icons.hashValue):\(url.path)" as NSString
        if let i = cache.object(forKey: key) { return i }
        let i = theme.icons.flatMap { icons in
            ThemeIcon(url: url).map { icon in
                // Une seule image par sorte d'icône, partagée par tous les fichiers
                let k = ThemeKey(icon: icon, icons: icons)
                if let shared = drawn[k] { return shared }
                let image = icon.image(icons)
                drawn[k] = image
                return image
            }
        } ?? NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(i, forKey: key)
        return i
    }
}
