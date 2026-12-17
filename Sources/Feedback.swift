import AppKit

/// Menu Aide : signaler un problème (ticket GitHub public) ou envoyer un commentaire (courriel privé).
/// Rien n'est envoyé automatiquement : la page ou le courriel s'ouvre, déjà rempli avec les versions,
/// et l'utilisateur décide de l'envoyer.
@MainActor
final class Feedback: NSObject {
    static let shared = Feedback()

    static let issuesURL = "https://github.com/webselect/explorateur-mac/issues"
    static let email = "explorer@andreparent.com"

    /// Ex. : « Explorateur 1.0 (1) · macOS 26.3 (25D123) · Apple Silicon · en-CA »
    var systemSummary: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var osText = "\(os.majorVersion).\(os.minorVersion)"
        if os.patchVersion > 0 { osText += ".\(os.patchVersion)" }
        if let b = Self.osBuild { osText += " (\(b))" }
        #if arch(arm64)
        let chip = "Apple Silicon"
        #else
        let chip = "Intel"
        #endif
        let lang = Bundle.main.preferredLocalizations.first ?? "?"
        return "Explorateur \(short) (\(build)) · macOS \(osText) · \(chip) · \(lang)"
    }

    private static var osBuild: String? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    /// Formulaire GitHub « bogue » avec le champ Version déjà rempli.
    var bugReportURL: URL {
        var c = URLComponents(string: Self.issuesURL + "/new")!
        c.queryItems = [URLQueryItem(name: "template", value: "bogue.yml"),
                        URLQueryItem(name: "version", value: systemSummary)]
        return c.url!
    }

    var feedbackMailURL: URL {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = Self.email
        let body = "\(String(localized: "Écrivez votre commentaire ici."))\n\n\n— \(systemSummary)"
        c.queryItems = [URLQueryItem(name: "subject", value: String(localized: "Commentaire sur Explorateur")),
                        URLQueryItem(name: "body", value: body)]
        return c.url!
    }

    @objc func reportBug(_ sender: Any?) {
        NSWorkspace.shared.open(bugReportURL)
    }

    @objc func showKnownIssues(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: Self.issuesURL)!)
    }

    @objc func sendFeedback(_ sender: Any?) {
        if NSWorkspace.shared.urlForApplication(toOpen: feedbackMailURL) != nil,
           NSWorkspace.shared.open(feedbackMailURL) {
            return
        }
        // Aucune app de courriel : on copie l'adresse et on l'affiche.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.email, forType: .string)
        let alert = NSAlert()
        alert.messageText = String(localized: "Aucune application de courriel n'est configurée")
        alert.informativeText = String(localized: "Écrivez-nous à \(Self.email). L'adresse a été copiée.")
        alert.addButton(withTitle: String(localized: "OK"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
