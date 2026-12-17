import AppKit
import SwiftUI
import CryptoKit

// Essai façon WinRAR : 60 jours d'essai, puis l'app reste entièrement utilisable ;
// un rappel invite à acheter une licence (au plus une fois par jour). Une clé de licence
// signée (vérifiée hors ligne) supprime le rappel.

struct LicenseInfo: Equatable {
    let name: String
    let email: String
}

@MainActor
final class Licensing: ObservableObject {
    static let shared = Licensing()

    static let trialDays = 60
    /// Clé publique Ed25519 : vérifie les clés générées avec tools/license.swift (la clé privée n'est pas dans le dépôt).
    nonisolated private static let publicKeyBase64 = "gAfijageDu+IK+/MFWlRVCeQzbsqvUptrINyJvnx59E="

    /// Page d'achat : clé « ExplorateurPurchaseURL » de Info.plist.
    static var purchaseURL: URL {
        if let s = Bundle.main.object(forInfoDictionaryKey: "ExplorateurPurchaseURL") as? String, let u = URL(string: s) { return u }
        return URL(string: "https://github.com/webselect/explorateur-mac#licence")!
    }

    @Published private(set) var license: LicenseInfo?

    private let defaults = UserDefaults.standard
    private enum Key {
        static let trialStart = "trialStart"
        static let licenseKey = "licenseKey"
        static let lastReminder = "lastTrialReminder"
    }

    private init() {
        if defaults.object(forKey: Key.trialStart) == nil {
            defaults.set(Date(), forKey: Key.trialStart)
        }
        if let key = defaults.string(forKey: Key.licenseKey) {
            license = Self.verify(key)
        }
    }

    // MARK: État de l'essai

    var trialStart: Date { defaults.object(forKey: Key.trialStart) as? Date ?? Date() }

    var daysUsed: Int {
        let cal = Calendar.current
        return max(0, cal.dateComponents([.day], from: cal.startOfDay(for: trialStart), to: cal.startOfDay(for: Date())).day ?? 0)
    }

    var daysLeft: Int { max(0, Self.trialDays - daysUsed) }
    var isRegistered: Bool { license != nil }
    var trialExpired: Bool { !isRegistered && daysLeft == 0 }

    var statusText: String {
        if let license { return "Enregistré au nom de \(license.name)" }
        if trialExpired { return "Période d'essai terminée (\(daysUsed) jours d'utilisation)" }
        return "Version d'essai : \(daysLeft) jour\(daysLeft > 1 ? "s" : "") restant\(daysLeft > 1 ? "s" : "")"
    }

    /// Rappel au plus une fois par jour, seulement une fois l'essai terminé.
    func shouldRemind() -> Bool {
        guard trialExpired else { return false }
        if let last = defaults.object(forKey: Key.lastReminder) as? Date, Calendar.current.isDateInToday(last) { return false }
        return true
    }

    func markReminded() { defaults.set(Date(), forKey: Key.lastReminder) }

    // MARK: Clés de licence

    /// Enregistre une clé. Retourne la licence si la clé est valide.
    @discardableResult
    func register(_ rawKey: String) -> LicenseInfo? {
        let key = rawKey.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let info = Self.verify(key) else { return nil }
        defaults.set(key, forKey: Key.licenseKey)
        license = info
        return info
    }

    func unregister() {
        defaults.removeObject(forKey: Key.licenseKey)
        license = nil
    }

    /// Format : « EXPL-<charge utile JSON en base64url>.<signature Ed25519 en base64url> ».
    nonisolated static func verify(_ key: String) -> LicenseInfo? {
        guard key.hasPrefix("EXPL-") else { return nil }
        let parts = key.dropFirst(5).split(separator: ".")
        guard parts.count == 2,
              let payload = fromBase64URL(String(parts[0])),
              let signature = fromBase64URL(String(parts[1])),
              let pubData = Data(base64Encoded: publicKeyBase64),
              let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData),
              pub.isValidSignature(signature, for: payload),
              let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let name = json["n"] as? String
        else { return nil }
        return LicenseInfo(name: name, email: json["e"] as? String ?? "")
    }

    nonisolated private static func fromBase64URL(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    // MARK: Interface

    private var licenseWindow: NSWindow?

    func showLicenseWindow() {
        if let w = licenseWindow {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let host = NSHostingController(rootView: LicenseView(licensing: self))
        host.sizingOptions = [.preferredContentSize]
        let w = NSWindow(contentViewController: host)
        w.title = "Licence d'Explorateur"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.setContentSize(host.view.fittingSize)
        // Centré sur l'écran de la fenêtre active
        if let screen = (NSApp.keyWindow ?? NSApp.mainWindow)?.screen ?? NSScreen.main {
            let f = screen.visibleFrame
            w.setFrameOrigin(NSPoint(x: f.midX - w.frame.width / 2, y: f.midY - w.frame.height / 2 + f.height / 8))
        }
        licenseWindow = w
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Rappel façon WinRAR, en feuille sur la fenêtre : n'empêche jamais d'utiliser l'app.
    func remindIfNeeded(on window: NSWindow) {
        guard shouldRemind(), window.attachedSheet == nil else { return }
        markReminded()
        let alert = NSAlert()
        alert.messageText = "Votre période d'essai de \(Self.trialDays) jours est terminée"
        alert.informativeText = """
        Explorateur reste entièrement utilisable. Si vous l'appréciez et l'utilisez \
        régulièrement, merci d'acheter une licence : elle soutient son développement \
        et supprime ce rappel.
        """
        alert.icon = NSApp.applicationIconImage
        alert.addButton(withTitle: "Fermer")
        alert.addButton(withTitle: "Acheter une licence…")
        alert.addButton(withTitle: "Saisir une clé…")
        alert.beginSheetModal(for: window) { response in
            switch response {
            case .alertSecondButtonReturn: NSWorkspace.shared.open(Self.purchaseURL)
            case .alertThirdButtonReturn: Task { @MainActor in Licensing.shared.showLicenseWindow() }
            default: break
            }
        }
    }
}

// MARK: - Fenêtre « Licence »

struct LicenseView: View {
    @ObservedObject var licensing: Licensing
    @State private var keyText = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Explorateur").font(.title2.bold())
                    Label(licensing.statusText, systemImage: licensing.isRegistered ? "checkmark.seal.fill"
                          : (licensing.trialExpired ? "clock.badge.exclamationmark" : "clock"))
                        .foregroundStyle(licensing.isRegistered ? .green : (licensing.trialExpired ? .orange : .secondary))
                }
            }

            if let license = licensing.license {
                Text("Merci pour votre soutien\(license.name.isEmpty ? "" : ", \(license.name)") !")
                if !license.email.isEmpty {
                    Text(license.email).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Retirer la licence de ce Mac") { licensing.unregister() }
                }
            } else {
                Text(licensing.trialExpired
                     ? "L'essai est terminé, mais Explorateur reste utilisable. Une licence supprime le rappel et soutient le projet."
                     : "Toutes les fonctions sont disponibles pendant l'essai, et le restent ensuite. Une licence supprime le rappel de fin d'essai.")
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Clé de licence").font(.headline)
                    TextField("EXPL-…", text: $keyText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(3...5)
                    if let error {
                        Text(error).foregroundStyle(.red).font(.callout)
                    }
                }

                HStack {
                    Button("Acheter une licence…") { NSWorkspace.shared.open(Licensing.purchaseURL) }
                    Spacer()
                    Button("Enregistrer") {
                        if licensing.register(keyText) == nil {
                            error = "Cette clé n'est pas valide. Vérifiez qu'elle a été copiée en entier."
                        } else {
                            error = nil
                            keyText = ""
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(22)
        .frame(width: 460)
    }
}
