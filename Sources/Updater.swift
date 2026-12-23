import AppKit
import SwiftUI
import CryptoKit

/// Mises à jour : l'app regarde la dernière version publiée sur GitHub au lancement puis une fois par jour.
/// Pas de fenêtre qui surgit : une petite pastille dans la barre d'état des fenêtres et un élément
/// dans le menu de l'icône. Un clic, une confirmation, et l'app se remplace puis se relance.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    struct Release: Equatable {
        let version: String
        let notes: String
        let dmg: URL
        let sha256: String
        let signature: URL
        let page: URL
    }

    enum Phase: Equatable { case idle, downloading, installing }

    @Published private(set) var available: Release?
    @Published private(set) var phase: Phase = .idle

    private let api = URL(string: "https://api.github.com/repos/webselect/explorateur-mac/releases/latest")!
    private let skippedKey = "updateSkippedVersion"
    private var timer: Timer?

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { Task { await self.check(manual: false) } }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in
            Task { @MainActor in await Updater.shared.check(manual: false) }
        }
    }

    // MARK: Vérification

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL; let digest: String? }
        let tag_name: String
        let body: String?
        let html_url: URL
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    func check(manual: Bool) async {
        guard phase == .idle else { return }
        var req = URLRequest(url: api, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Explorateur/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let gh = try? JSONDecoder().decode(GitHubRelease.self, from: data),
              !gh.draft, !gh.prerelease,
              let asset = gh.assets.first(where: { $0.name == "Explorateur.dmg" }),
              let signature = gh.assets.first(where: { $0.name == "Explorateur.dmg.sig" }),
              let digest = asset.digest, digest.hasPrefix("sha256:"),
              [asset.browser_download_url, signature.browser_download_url, gh.html_url]
                  .allSatisfy({ $0.scheme == "https" && $0.host == "github.com" }) else {
            if manual { info(String(localized: "Impossible de vérifier les mises à jour. Vérifiez votre connexion Internet.")) }
            return
        }
        let version = gh.tag_name.hasPrefix("v") ? String(gh.tag_name.dropFirst()) : gh.tag_name
        guard Self.isNewer(version, than: Self.currentVersion) else {
            available = nil
            if manual { info(String(localized: "Vous avez la dernière version d'Explorateur (\(Self.currentVersion)).")) }
            return
        }
        let release = Release(version: version, notes: gh.body ?? "", dmg: asset.browser_download_url, sha256: String(digest.dropFirst(7)),
                              signature: signature.browser_download_url, page: gh.html_url)
        if manual {
            available = release
            promptInstall()
        } else if UserDefaults.standard.string(forKey: skippedKey) != version {
            available = release
        }
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Les puces de la section « Nouveautés » (ou « What's new » hors français) des notes de version.
    private func highlights(_ notes: String) -> String {
        let french = (Locale.preferredLanguages.first ?? "fr").hasPrefix("fr")
        let heading = french ? "### Nouveautés" : "### What's new"
        var inSection = false
        var lines: [String] = []
        for raw in notes.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("###") { if inSection { break }; inSection = line.hasPrefix(heading); continue }
            if inSection && line.hasPrefix("- ") {
                lines.append("• " + line.dropFirst(2).replacingOccurrences(of: "**", with: ""))
            }
        }
        return lines.prefix(6).joined(separator: "\n")
    }

    // MARK: Installation

    func promptInstall() {
        guard let r = available, phase == .idle else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Explorateur \(r.version) est disponible")
        var text = String(localized: "Vous avez la version \(Self.currentVersion).")
        let news = highlights(r.notes)
        if !news.isEmpty { text += "\n\n" + news }
        text += "\n\n" + String(localized: "Explorateur va se fermer, se mettre à jour et se rouvrir.")
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "Mettre à jour"))
        alert.addButton(withTitle: String(localized: "Plus tard"))
        alert.addButton(withTitle: String(localized: "Ignorer cette version"))
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            install(r)
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(r.version, forKey: skippedKey)
            available = nil
        default:
            break
        }
    }

    private func install(_ r: Release) {
        if TransferJob.active > 0 {
            info(String(localized: "Une copie est en cours. Réessayez quand elle sera terminée."))
            return
        }
        phase = .downloading
        Task {
            do {
                // La signature est vérifiée avant même de télécharger l'image disque
                let (sig, sigResp) = try await URLSession.shared.data(from: r.signature)
                guard (sigResp as? HTTPURLResponse)?.statusCode == 200, sig.count < 1024,
                      Self.isSigned(version: r.version, sha256: r.sha256, signature: String(decoding: sig, as: UTF8.self)) else {
                    throw UpdateError(errorDescription: String(localized: "La signature de la mise à jour n'est pas valide. Rien n'a été installé."))
                }
                let (tmp, resp) = try await URLSession.shared.download(from: r.dmg)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let dmg = FileManager.default.temporaryDirectory.appendingPathComponent("Explorateur-\(r.version)-\(UUID().uuidString.prefix(8)).dmg")
                try FileManager.default.moveItem(at: tmp, to: dmg)
                phase = .installing
                let app = try await Task.detached(priority: .userInitiated) {
                    try Self.replaceApp(with: dmg, expected: r.version, sha256: r.sha256)
                }.value
                try? FileManager.default.removeItem(at: dmg)
                Self.relaunch(app)
            } catch {
                phase = .idle
                let alert = NSAlert()
                alert.messageText = String(localized: "La mise à jour n'a pas pu s'installer.")
                alert.informativeText = error.localizedDescription + "\n\n"
                    + String(localized: "Vous pouvez la télécharger et l'installer vous-même.")
                alert.addButton(withTitle: String(localized: "Ouvrir la page de téléchargement"))
                alert.addButton(withTitle: String(localized: "Fermer"))
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(r.page) }
            }
        }
    }

    private struct UpdateError: LocalizedError {
        let errorDescription: String?
    }

    /// Clé publique Ed25519 des mises à jour (la clé privée reste chez l'éditeur : tools/sign-update.swift).
    /// Même quelqu'un qui prendrait le contrôle des versions publiées sur GitHub ne pourrait pas faire installer la sienne.
    nonisolated private static let publicKeyBase64 = "BWSJH+0Vsrrd5+cq3fQVYdk5MA+AxUyTlkCvsmO376o="

    /// Signature de « explorateur-maj:<version>:<sha256> », en base64.
    nonisolated static func isSigned(version: String, sha256: String, signature: String) -> Bool {
        guard let raw = Data(base64Encoded: publicKeyBase64), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let sig = Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return key.isValidSignature(sig, for: Data("explorateur-maj:\(version):\(sha256.lowercased())".utf8))
    }

    /// Vérifie l'image disque, puis remplace l'app en place par sa nouvelle version.
    nonisolated private static func replaceApp(with dmg: URL, expected version: String, sha256: String) throws -> URL {
        let fm = FileManager.default
        let digest = SHA256.hash(data: try Data(contentsOf: dmg)).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256.lowercased() else {
            throw UpdateError(errorDescription: String(localized: "Le fichier téléchargé est endommagé."))
        }
        let mount = fm.temporaryDirectory.appendingPathComponent("explorateur-maj-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        defer {
            run("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"])
            try? fm.removeItem(at: mount)
        }
        guard run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-quiet", "-mountpoint", mount.path]) else {
            throw UpdateError(errorDescription: String(localized: "Le fichier téléchargé est endommagé."))
        }
        let newApp = mount.appendingPathComponent("Explorateur.app")
        guard let bundle = Bundle(url: newApp),
              bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
            throw UpdateError(errorDescription: String(localized: "Le fichier téléchargé n'est pas la bonne version d'Explorateur."))
        }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path]) else {
            throw UpdateError(errorDescription: String(localized: "Le fichier téléchargé est endommagé."))
        }
        let current = Bundle.main.bundleURL
        let staged = current.deletingLastPathComponent().appendingPathComponent(".Explorateur-\(version)-\(UUID().uuidString.prefix(8)).app")
        do {
            try fm.copyItem(at: newApp, to: staged)
            _ = try fm.replaceItemAt(current, withItemAt: staged)
        } catch {
            try? fm.removeItem(at: staged)
            throw error
        }
        return current
    }

    @discardableResult
    nonisolated private static func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// Relance la nouvelle version dès que celle-ci est fermée.
    private static func relaunch(_ app: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func info(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

/// Pastille discrète dans la barre d'état d'une fenêtre quand une mise à jour est disponible.
struct UpdateBadge: View {
    @Environment(\.theme) private var theme
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        if let r = updater.available {
            Button { updater.promptInstall() } label: {
                HStack(spacing: 4) {
                    switch updater.phase {
                    case .idle:
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Mise à jour \(r.version) disponible")
                    case .downloading:
                        ProgressView().controlSize(.mini)
                        Text("Téléchargement de la mise à jour…")
                    case .installing:
                        ProgressView().controlSize(.mini)
                        Text("Installation de la mise à jour…")
                    }
                }
                .foregroundStyle(theme.accent)
            }
            .buttonStyle(.borderless)
            .disabled(updater.phase != .idle)
            .help(String(localized: "Installer Explorateur \(r.version)"))
        }
    }
}
