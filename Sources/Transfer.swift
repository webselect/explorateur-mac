import AppKit
import SwiftUI

// MARK: - Avancement partagé entre le fil de copie et l'interface

struct TransferState: Sendable {
    var preparing = true
    var totalBytes: Int64 = 0
    var doneBytes: Int64 = 0
    var totalItems = 0
    var doneItems = 0
    var current = ""
    var waitingForUser = false
}

final class TransferCounters: @unchecked Sendable {
    private let lock = NSLock()
    private var state = TransferState()
    private var _cancelled = false

    var cancelled: Bool { lock.withLock { _cancelled } }
    func cancel() { lock.withLock { _cancelled = true } }
    func update(_ change: (inout TransferState) -> Void) { lock.withLock { change(&state) } }
    var snapshot: TransferState { lock.withLock { state } }
}

// MARK: - Conflits de noms

enum ConflictChoice: Sendable { case replace, rename, skip, cancel }

struct ConflictInfo: Sendable {
    let source: URL
    let existing: URL
    let renamedTo: String
    /// Conflits qui restent après celui-ci (pour « Faire de même… »)
    let remaining: Int
}

@MainActor
enum ConflictPrompt {
    /// Appelé depuis le fil de copie : pose la question sur le fil principal et attend la réponse.
    nonisolated static func askFromWorker(_ info: ConflictInfo) -> (ConflictChoice, applyToAll: Bool) {
        final class Box: @unchecked Sendable { var value: (ConflictChoice, Bool) = (.cancel, false) }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            MainActor.assumeIsolated { box.value = ask(info) }
            done.signal()
        }
        done.wait()
        return box.value
    }

    static func ask(_ info: ConflictInfo) -> (ConflictChoice, Bool) {
        let name = info.existing.lastPathComponent
        let folder = FileItem.displayName(for: info.existing.deletingLastPathComponent())
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "« \(name) » existe déjà dans « \(folder) ».")
        alert.informativeText = [
            String(localized: "Élément existant : \(describe(info.existing))"),
            String(localized: "Nouvel élément : \(describe(info.source))"),
            "",
            String(localized: "Remplacer : l'élément existant est mis à la corbeille."),
            String(localized: "Renommer : le nouvel élément s'appellera « \(info.renamedTo) »."),
        ].joined(separator: "\n")
        alert.addButton(withTitle: String(localized: "Remplacer"))
        alert.addButton(withTitle: String(localized: "Renommer"))
        alert.addButton(withTitle: String(localized: "Ignorer"))
        let cancel = alert.addButton(withTitle: String(localized: "action.cancel", defaultValue: "Annuler"))
        cancel.keyEquivalent = "\u{1b}"
        if info.remaining > 0 {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = info.remaining == 1
                ? String(localized: "Faire de même pour l'autre conflit")
                : String(localized: "Faire de même pour les \(info.remaining) autres conflits")
        }
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        let all = alert.suppressionButton?.state == .on
        switch response {
        case .alertFirstButtonReturn: return (.replace, all)
        case .alertSecondButtonReturn: return (.rename, all)
        case .alertThirdButtonReturn: return (.skip, all)
        default: return (.cancel, false)
        }
    }

    private static func describe(_ url: URL) -> String {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
        let date = Fmt.date(v?.contentModificationDate)
        if v?.isDirectory == true { return String(localized: "dossier, modifié le \(date)") }
        return String(localized: "\(Fmt.size(Int64(v?.fileSize ?? 0))), modifié le \(date)")
    }
}

// MARK: - Copie et déplacement (hors fil principal)

struct TransferResult: Sendable {
    var created: [URL] = []
    var errors: [String] = []
    var cancelled = false
}

/// Contexte passé au rappel de copyfile : avance des octets du fichier en cours.
private final class CopyContext {
    let counters: TransferCounters
    var last: Int64 = 0
    init(_ counters: TransferCounters) { self.counters = counters }
    func advance(to copied: Int64) {
        let delta = copied - last
        last = copied
        if delta > 0 { counters.update { $0.doneBytes += delta } }
    }
}

private let copyCallback: copyfile_callback_t = { what, stage, state, src, _, ctx in
    guard let ctx else { return COPYFILE_CONTINUE }
    let c = Unmanaged<CopyContext>.fromOpaque(ctx).takeUnretainedValue()
    if c.counters.cancelled { return COPYFILE_QUIT }
    if what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS {
        var copied: off_t = 0
        if copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied) == 0 { c.advance(to: Int64(copied)) }
    } else if what == COPYFILE_RECURSE_FILE, let src {
        if stage == COPYFILE_START {
            c.last = 0
            let name = (String(cString: src) as NSString).lastPathComponent
            c.counters.update { $0.current = name }
        } else if stage == COPYFILE_FINISH {
            // Fichier cloné (même disque APFS) : aucune progression de données, on le compte en entier
            var st = stat()
            if lstat(src, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG { c.advance(to: Int64(st.st_size)) }
            c.last = 0
        }
    }
    return COPYFILE_CONTINUE
}

extension FileOps {
    private struct Step {
        let src: URL
        let sameFolder: Bool
        let rename: Bool      // déplacement sur le même disque : simple changement de nom, instantané
        let size: Int64
    }

    private struct TrashError: LocalizedError {
        let underlying: Error
        var errorDescription: String? {
            String(localized: "impossible de mettre l'élément existant à la corbeille, il n'a pas été remplacé (\(underlying.localizedDescription))")
        }
    }

    private static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil   // ne suit pas les liens
    }

    /// Taille des fichiers d'un élément (récursive pour un dossier).
    private static func itemSize(_ url: URL, counters: TransferCounters) -> Int64 {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return 0 }
        if (st.st_mode & S_IFMT) == S_IFREG { return Int64(st.st_size) }
        guard (st.st_mode & S_IFMT) == S_IFDIR,
              let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                                     options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        var n = 0
        while let u = e.nextObject() as? URL {
            if let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true {
                total += Int64(v.fileSize ?? 0)
            }
            n += 1
            if n % 500 == 0 && counters.cancelled { break }
        }
        return total
    }

    /// Copie récursive avec progression ; clone les fichiers quand le disque le permet (APFS).
    private static func copyItem(_ src: URL, to dest: URL, counters: TransferCounters) throws {
        guard !exists(dest) else { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: dest.path]) }
        let ctx = CopyContext(counters)
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(copyCallback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(ctx).toOpaque())
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_CLONE)
        let result = withExtendedLifetime(ctx) { copyfile(src.path, dest.path, state, flags) }
        if result != 0 {
            let err = errno
            // Copie partielle (c'est nous qui venons de la créer) : on l'enlève
            try? FileManager.default.removeItem(at: dest)
            if counters.cancelled { throw CancellationError() }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
    }

    /// Copie ou déplace des éléments dans `dir`, avec progression et question en cas de conflit de nom.
    /// Un élément remplacé est mis à la corbeille, jamais supprimé définitivement.
    static func transfer(_ sources: [URL], to dir: URL, move: Bool, counters: TransferCounters,
                         ask: (ConflictInfo) -> (ConflictChoice, applyToAll: Bool)) -> TransferResult {
        var result = TransferResult()
        let fm = FileManager.default
        let destDir = dir.standardizedFileURL
        let destVolume = volumeID(destDir)

        // 1. Préparation : vérifications et taille totale
        var steps: [Step] = []
        for src in sources {
            if counters.cancelled { result.cancelled = true; return result }
            let s = src.standardizedFileURL
            let parent = s.deletingLastPathComponent().standardizedFileURL
            if move && parent.path == destDir.path { continue }
            if destDir.path == s.path || destDir.path.hasPrefix(s.path + "/") {
                result.errors.append(String(localized: "Impossible de placer « \(s.lastPathComponent) » dans lui-même."))
                continue
            }
            let rename = move && (volumeID(s)?.isEqual(destVolume) ?? false)
            steps.append(Step(src: s, sameFolder: parent.path == destDir.path, rename: rename,
                              size: rename ? 0 : itemSize(s, counters: counters)))
        }
        counters.update {
            $0.totalItems = steps.count
            $0.totalBytes = steps.reduce(0) { $0 + $1.size }
            $0.preparing = false
        }
        var conflictsLeft = steps.filter { !$0.sameFolder && exists(destDir.appendingPathComponent($0.src.lastPathComponent)) }.count
        var remembered: ConflictChoice?
        var doneBase: Int64 = 0

        // 2. Copie ou déplacement de chaque élément
        stepLoop: for step in steps {
            if counters.cancelled { result.cancelled = true; break }
            let s = step.src
            let name = s.lastPathComponent
            let isDir = (try? s.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            counters.update { $0.current = name }
            defer {
                doneBase += step.size
                counters.update { [doneBase] in $0.doneItems += 1; $0.doneBytes = doneBase }
            }

            var dest = destDir.appendingPathComponent(name)
            var replacing: URL?
            if step.sameFolder {
                dest = uniqueDestination(for: name, in: destDir, isDirectory: isDir, copySuffix: true)
            } else if exists(dest) {
                conflictsLeft -= 1
                let renamed = uniqueDestination(for: name, in: destDir, isDirectory: isDir, copySuffix: false)
                let choice: ConflictChoice
                if let remembered {
                    choice = remembered
                } else {
                    counters.update { $0.waitingForUser = true }
                    let answer = ask(ConflictInfo(source: s, existing: dest, renamedTo: renamed.lastPathComponent,
                                                  remaining: conflictsLeft))
                    counters.update { $0.waitingForUser = false }
                    if answer.applyToAll { remembered = answer.0 }
                    choice = answer.0
                }
                switch choice {
                case .cancel:
                    result.cancelled = true
                    break stepLoop
                case .skip:
                    continue stepLoop
                case .rename:
                    dest = renamed
                case .replace:
                    if s.path.hasPrefix(dest.path + "/") {
                        result.errors.append(String(localized: "Impossible de remplacer « \(name) » : il contient l'élément à déplacer."))
                        continue stepLoop
                    }
                    replacing = dest
                }
            }

            do {
                if step.rename {
                    if let old = replacing {
                        do { try fm.trashItem(at: old, resultingItemURL: nil) } catch { throw TrashError(underlying: error) }
                    }
                    try fm.moveItem(at: s, to: dest)
                } else {
                    // En cas de remplacement, on copie d'abord sous un nom provisoire : l'élément existant
                    // ne va à la corbeille qu'une fois la copie réussie
                    let target = replacing == nil ? dest
                        : destDir.appendingPathComponent(".\(name).explorateur-\(UUID().uuidString.prefix(8))")
                    try copyItem(s, to: target, counters: counters)
                    if let old = replacing {
                        do { try fm.trashItem(at: old, resultingItemURL: nil) } catch {
                            try? fm.removeItem(at: target)
                            throw TrashError(underlying: error)
                        }
                        try fm.moveItem(at: target, to: dest)
                    }
                    if move { try fm.removeItem(at: s) }   // déplacement vers un autre disque : copie puis retrait de l'original
                }
                result.created.append(dest)
            } catch is CancellationError {
                result.cancelled = true
                break
            } catch {
                result.errors.append(String(localized: "« \(name) » : \(error.localizedDescription)"))
            }
        }
        return result
    }
}

// MARK: - Fenêtre d'avancement

@MainActor
final class TransferJob: ObservableObject {
    static private(set) var active = 0

    let counters = TransferCounters()
    let title: String
    @Published private(set) var state = TransferState()
    @Published private(set) var bytesPerSecond: Double = 0
    private var window: NSWindow?
    private var timer: Timer?
    private let started = Date()
    private var copyStarted: Date?

    init(sources: [URL], dest: URL, move: Bool) {
        let folder = FileItem.displayName(for: dest)
        if sources.count == 1 {
            let name = sources[0].lastPathComponent
            title = move ? String(localized: "Déplacement de « \(name) » vers « \(folder) »")
                         : String(localized: "Copie de « \(name) » vers « \(folder) »")
        } else {
            title = move ? String(localized: "Déplacement de \(sources.count) éléments vers « \(folder) »")
                         : String(localized: "Copie de \(sources.count) éléments vers « \(folder) »")
        }
    }

    func begin() {
        Self.active += 1
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func end() {
        Self.active -= 1
        timer?.invalidate()
        timer = nil
        window?.close()
        window = nil
    }

    func cancel() { counters.cancel() }

    var fraction: Double {
        if state.totalBytes > 0 { return min(1, Double(state.doneBytes) / Double(state.totalBytes)) }
        return state.totalItems > 0 ? Double(state.doneItems) / Double(state.totalItems) : 0
    }

    var remainingText: String? {
        guard state.totalBytes > 0, bytesPerSecond > 0, let copyStarted, Date().timeIntervalSince(copyStarted) > 2 else { return nil }
        let seconds = Double(state.totalBytes - state.doneBytes) / bytesPerSecond
        let f = DateComponentsFormatter()
        f.unitsStyle = .abbreviated
        f.maximumUnitCount = 2
        f.allowedUnits = seconds >= 60 ? [.hour, .minute] : [.second]
        guard let text = f.string(from: max(1, seconds)) else { return nil }
        return String(localized: "Temps restant : \(text)")
    }

    private func tick() {
        state = counters.snapshot
        if !state.preparing && copyStarted == nil { copyStarted = Date() }
        if let copyStarted {
            let elapsed = Date().timeIntervalSince(copyStarted)
            if elapsed > 0.5 { bytesPerSecond = Double(state.doneBytes) / elapsed }
        }
        // Rien ne s'affiche pour une opération rapide
        if window == nil && !state.waitingForUser && Date().timeIntervalSince(started) > 0.6 { show() }
    }

    private func show() {
        let host = NSHostingController(rootView: TransferProgressView(job: self))
        let win = NSWindow(contentViewController: host)
        win.styleMask = [.titled, .miniaturizable]
        win.title = String(localized: "Explorateur")
        win.isReleasedWhenClosed = false
        win.setContentSize(host.view.fittingSize)
        if let parent = NSApp.keyWindow ?? NSApp.mainWindow {
            let p = parent.frame, s = win.frame.size
            win.setFrameOrigin(NSPoint(x: p.midX - s.width / 2, y: p.midY - s.height / 2))
        } else {
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        window = win
    }
}

struct TransferProgressView: View {
    @ObservedObject var job: TransferJob

    var body: some View {
        let s = job.state
        VStack(alignment: .leading, spacing: 8) {
            Text(job.title)
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)
            if s.preparing {
                ProgressView().progressViewStyle(.linear)
                Text("Préparation…").foregroundStyle(.secondary)
            } else {
                ProgressView(value: job.fraction)
                HStack {
                    if s.totalBytes > 0 {
                        Text("\(Int(job.fraction * 100)) % — \(Fmt.size(s.doneBytes)) sur \(Fmt.size(s.totalBytes))")
                    } else {
                        Text("Élément \(min(s.doneItems + 1, s.totalItems)) sur \(s.totalItems)")
                    }
                    Spacer()
                    if let remaining = job.remainingText { Text(remaining) }
                }
                .font(.callout)
                .monospacedDigit()
                Text(s.current)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack {
                Spacer()
                Button(String(localized: "action.cancel", defaultValue: "Annuler")) { job.cancel() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 440)
    }
}
