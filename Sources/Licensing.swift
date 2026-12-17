import AppKit
import SwiftUI
import CryptoKit

// Essai façon WinRAR : 60 jours d'essai, puis l'app reste entièrement utilisable ;
// un rappel invite à acheter une licence (au plus une fois toutes les 5 heures). Une clé de licence
// signée (vérifiée hors ligne) supprime le rappel.
//
// Parrainage : chaque installation a un jeton secret (UUID) et un code public dérivé (6 caractères).
// Un ami qui entre ce code et utilise l'app 3 jours différents retire 5 $ du prix du parrain
// (le calcul et le compteur se font sur le site de vente).

struct LicenseInfo: Equatable {
    let name: String
    let email: String
}

/// Ce que le site sait des parrainages de cette installation.
struct ReferralStatus: Equatable {
    let count: Int
    let price: String
    let free: Bool
    let redeemed: Bool
}

@MainActor
final class Licensing: ObservableObject {
    static let shared = Licensing()

    static let trialDays = 60
    static let reminderInterval: TimeInterval = 5 * 3600
    static let referralDaysRequired = 3
    /// Clé publique Ed25519 : vérifie les clés générées avec tools/license.swift (la clé privée n'est pas dans le dépôt).
    nonisolated private static let publicKeyBase64 = "gAfijageDu+IK+/MFWlRVCeQzbsqvUptrINyJvnx59E="

    /// Site de vente : clé « ExplorateurSiteURL » de Info.plist (réglage du même nom pour tester en local).
    static var siteURL: String {
        let s = UserDefaults.standard.string(forKey: "ExplorateurSiteURL")
            ?? Bundle.main.object(forInfoDictionaryKey: "ExplorateurSiteURL") as? String
            ?? "https://explorateur.andreparent.com"
        return s.hasSuffix("/") ? String(s.dropLast()) : s
    }

    /// Page d'achat ; le jeton permet au site d'appliquer les rabais de parrainage de cette installation.
    var purchaseURL: URL { URL(string: "\(Self.siteURL)/?t=\(installToken)#acheter")! }
    var referralLink: String { "\(Self.siteURL)/?ref=\(referralCode)" }

    @Published private(set) var license: LicenseInfo?
    @Published private(set) var referralStatus: ReferralStatus?
    @Published private(set) var referredBy: String?
    @Published private(set) var referralClaimed = false
    @Published var referralMessage: String?
    private var claimInFlight = false

    private let defaults = UserDefaults.standard
    private enum Key {
        static let trialStart = "trialStart"
        static let licenseKey = "licenseKey"
        static let lastReminder = "lastTrialReminder"
        static let installToken = "installToken"
        static let referredBy = "referredBy"
        static let referralClaimed = "referralClaimed"
        static let usageDays = "usageDays"
    }

    let installToken: String
    let referralCode: String

    private init() {
        if defaults.object(forKey: Key.trialStart) == nil {
            defaults.set(Date(), forKey: Key.trialStart)
        }
        if let t = defaults.string(forKey: Key.installToken) {
            installToken = t
        } else {
            installToken = UUID().uuidString.uppercased()
            defaults.set(installToken, forKey: Key.installToken)
        }
        referralCode = Self.referralCode(for: installToken)
        referredBy = defaults.string(forKey: Key.referredBy)
        referralClaimed = defaults.bool(forKey: Key.referralClaimed)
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
        if let license { return String(localized: "Enregistré au nom de \(license.name)") }
        if trialExpired { return String(localized: "Période d'essai terminée (\(daysUsed) jours d'utilisation)") }
        return daysLeft == 1 ? String(localized: "Version d'essai : 1 jour restant")
            : String(localized: "Version d'essai : \(daysLeft) jours restants")
    }

    /// Rappel au plus une fois toutes les 5 heures, seulement une fois l'essai terminé.
    func shouldRemind() -> Bool {
        guard trialExpired else { return false }
        if let last = defaults.object(forKey: Key.lastReminder) as? Date,
           Date().timeIntervalSince(last) < Self.reminderInterval { return false }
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

    // MARK: Parrainage

    private static let codeAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    /// Code public dérivé du jeton : 6 premiers octets du SHA-256, 5 bits chacun (même calcul que le site).
    static func referralCode(for token: String) -> String {
        String(SHA256.hash(data: Data(token.utf8)).prefix(6).map { codeAlphabet[Int($0 & 31)] })
    }

    static func normalizeCode(_ raw: String) -> String? {
        let c = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard c.count == 6, c.allSatisfy({ codeAlphabet.contains($0) }) else { return nil }
        return c
    }

    var usageDays: [String] { defaults.stringArray(forKey: Key.usageDays) ?? [] }

    /// Appelé à chaque ouverture de fenêtre : compte les jours d'utilisation (pour valider un parrainage).
    func recordUsage() {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        let today = f.string(from: Date())
        var days = usageDays
        if !days.contains(today) {
            days.append(today)
            defaults.set(Array(days.suffix(10)), forKey: Key.usageDays)
        }
        Task { await claimReferralIfReady() }
    }

    /// Enregistre le code d'un ami (lien explorateur://parrain/CODE ou saisie). Retourne un message d'erreur, ou nil.
    @discardableResult
    func setReferrer(_ raw: String) -> String? {
        guard let code = Self.normalizeCode(raw) else {
            referralMessage = String(localized: "Ce code de parrainage n'est pas valide (6 caractères).")
            return referralMessage
        }
        guard code != referralCode else {
            referralMessage = String(localized: "C'est votre propre code : partagez-le plutôt avec vos amis !")
            return referralMessage
        }
        if referralClaimed {
            referralMessage = String(localized: "Votre parrainage a déjà été compté.")
            return referralMessage
        }
        referredBy = code
        defaults.set(code, forKey: Key.referredBy)
        referralMessage = nil
        Task { await claimReferralIfReady() }
        return nil
    }

    /// Après 3 jours d'utilisation, signale une seule fois au site que l'ami utilise l'app.
    func claimReferralIfReady() async {
        guard let ref = referredBy, !referralClaimed, !claimInFlight,
              usageDays.count >= Self.referralDaysRequired,
              let url = URL(string: "\(Self.siteURL)/api/referral/activate") else { return }
        claimInFlight = true
        defer { claimInFlight = false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["token": installToken, "ref": ref])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return } // hors ligne : on réessaiera plus tard
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if http.statusCode == 200 {
            referralClaimed = true
            defaults.set(true, forKey: Key.referralClaimed)
        } else if (400..<500).contains(http.statusCode) {
            // Refus définitif (déjà compté depuis ce réseau, propre code…) : on n'insiste pas
            referralClaimed = true
            defaults.set(true, forKey: Key.referralClaimed)
            referralMessage = body?["error"] as? String
        }
    }

    /// Nombre d'amis comptés et prix actuel, depuis le site.
    func refreshReferralStatus() async {
        guard let url = URL(string: "\(Self.siteURL)/api/referral/status?code=\(referralCode)"),
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        referralStatus = ReferralStatus(count: json["count"] as? Int ?? 0,
                                        price: json["price"] as? String ?? "",
                                        free: json["free"] as? Bool ?? false,
                                        redeemed: json["redeemed"] as? Bool ?? false)
    }

    // MARK: Interface

    private var licenseWindow: NSWindow?

    func showLicenseWindow() {
        Task { await refreshReferralStatus() }
        if let w = licenseWindow {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let host = NSHostingController(rootView: LicenseView(licensing: self))
        host.sizingOptions = [.preferredContentSize]
        let w = NSWindow(contentViewController: host)
        w.title = String(localized: "Licence d'Explorateur")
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
        alert.messageText = String(localized: "Votre période d'essai de \(Self.trialDays) jours est terminée")
        alert.informativeText = String(localized: """
        Explorateur reste entièrement utilisable. Si vous l'appréciez et l'utilisez \
        régulièrement, merci d'acheter une licence : elle soutient son développement \
        et supprime ce rappel.

        Astuce : chaque ami qui utilise Explorateur grâce à votre lien retire 5 $ \
        du prix. Avec 3 amis, la licence est gratuite.
        """)
        alert.icon = NSApp.applicationIconImage
        alert.addButton(withTitle: String(localized: "Fermer"))
        alert.addButton(withTitle: String(localized: "Acheter une licence…"))
        alert.addButton(withTitle: String(localized: "Parrainage et clé…"))
        let purchase = purchaseURL
        alert.beginSheetModal(for: window) { response in
            switch response {
            case .alertSecondButtonReturn: NSWorkspace.shared.open(purchase)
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
                license.name.isEmpty ? Text("Merci pour votre soutien !") : Text("Merci pour votre soutien, \(license.name) !")
                if !license.email.isEmpty {
                    Text(license.email).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Retirer la licence de ce Mac") { licensing.unregister() }
                }
                Divider()
                ReferralSection(licensing: licensing)
            } else {
                Text(licensing.trialExpired
                     ? "L'essai est terminé, mais Explorateur reste utilisable. Une licence supprime le rappel et soutient le projet."
                     : "Toutes les fonctions sont disponibles pendant l'essai, et le restent ensuite. Une licence supprime le rappel de fin d'essai.")
                    .fixedSize(horizontal: false, vertical: true)

                ReferralSection(licensing: licensing)
                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("Clé de licence").font(.headline)
                    TextField("EXPL-…", text: $keyText, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(2...4)
                    if let error {
                        Text(error).foregroundStyle(.red).font(.callout)
                    }
                }

                HStack {
                    Button(buyTitle) { NSWorkspace.shared.open(licensing.purchaseURL) }
                    Link("Conditions", destination: URL(string: "\(Licensing.siteURL)/conditions")!)
                        .font(.callout)
                    Spacer()
                    Button("Enregistrer") {
                        if licensing.register(keyText) == nil {
                            error = String(localized: "Cette clé n'est pas valide. Vérifiez qu'elle a été copiée en entier.")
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
        .frame(width: 500)
    }

    private var buyTitle: String {
        guard let st = licensing.referralStatus else { return String(localized: "Acheter une licence…") }
        return st.free ? String(localized: "Obtenir ma licence gratuite…") : String(localized: "Acheter une licence (\(st.price))…")
    }
}

/// Lien de parrainage, compteur d'amis et code d'un ami.
struct ReferralSection: View {
    @ObservedObject var licensing: Licensing
    @State private var copied = false
    @State private var friendCode = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Parrainage", systemImage: "gift").font(.headline)
                Spacer()
                Link("Ce qui est envoyé", destination: URL(string: "\(Licensing.siteURL)/confidentialite")!)
                    .font(.callout)
            }

            Text(summary)
                .foregroundStyle(licensing.referralStatus?.free == true ? .green : .primary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Text(licensing.referralLink)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                Button(copied ? "Copié ✓" : "Copier le lien") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(licensing.referralLink, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                }
            }

            if let ref = licensing.referredBy {
                Label(licensing.referralClaimed
                      ? String(localized: "Parrainé par \(ref) : c'est compté, merci !")
                      : String(localized: "Parrainé par \(ref) : comptera après \(Licensing.referralDaysRequired) jours d'utilisation (\(min(licensing.usageDays.count, Licensing.referralDaysRequired))/\(Licensing.referralDaysRequired))."),
                      systemImage: licensing.referralClaimed ? "checkmark.circle" : "hourglass")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    Text("Un ami vous a recommandé l'app ?").font(.callout)
                    TextField("Code", text: $friendCode)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.callout, design: .monospaced))
                        .frame(width: 90)
                        .onSubmit(submitFriend)
                    Button("Valider", action: submitFriend)
                        .disabled(friendCode.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let msg = licensing.referralMessage {
                Text(msg).font(.callout).foregroundStyle(.orange)
            }
        }
    }

    private var summary: String {
        let base = String(localized: "Chaque ami qui utilise Explorateur avec votre lien retire 5 $ de votre prix ; avec 3 amis, la licence est gratuite.")
        guard let st = licensing.referralStatus, !licensing.isRegistered else {
            return licensing.isRegistered ? String(localized: "Recommandez Explorateur : vos amis peuvent l'essayer gratuitement 60 jours.") : base
        }
        if st.count == 0 { return base }
        if st.redeemed { return String(localized: "Vos parrainages ont déjà servi pour une licence. Entrez la clé reçue ci-dessous.") }
        if st.free {
            return st.count == 1 ? String(localized: "1 ami parrainé : votre licence est gratuite !")
                : String(localized: "\(st.count) amis parrainés : votre licence est gratuite !")
        }
        return st.count == 1 ? String(localized: "1 ami parrainé : votre prix est maintenant de \(st.price).")
            : String(localized: "\(st.count) amis parrainés : votre prix est maintenant de \(st.price).")
    }

    private func submitFriend() {
        if licensing.setReferrer(friendCode) == nil { friendCode = "" }
    }
}
