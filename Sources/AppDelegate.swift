import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox

// MARK: - Contrôleur d'une fenêtre

@MainActor
final class ExplorerWindowController: NSWindowController, NSWindowDelegate {
    let model: ExplorerModel
    private var cancellables = Set<AnyCancellable>()

    init(model: ExplorerModel) {
        self.model = model
        let hosting = NSHostingController(rootView: ExplorerView(model: model))
        hosting.sizingOptions = []
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        win.contentViewController = hosting
        win.setContentSize(NSSize(width: 1060, height: 660))
        win.minSize = NSSize(width: 640, height: 380)
        win.isReleasedWhenClosed = false
        win.isRestorable = false
        win.tabbingIdentifier = "ExplorateurFenetre"
        super.init(window: win)
        win.delegate = self
        model.$current
            .receive(on: RunLoop.main)
            .sink { [weak win] url in
                win?.title = FileItem.displayName(for: url)
                win?.representedURL = url
            }
            .store(in: &cancellables)
        // Barre de titre aux couleurs du thème (@Published émet avant le changement : on utilise la valeur reçue)
        ThemeStore.shared.$theme
            .sink { [weak win] theme in
                win?.titlebarAppearsTransparent = theme.windowColor != nil
                win?.backgroundColor = theme.windowColor ?? .windowBackgroundColor
                win?.minSize.width = theme.minWidth
                if let win, win.frame.width < theme.minWidth {
                    var f = win.frame
                    f.size.width = theme.minWidth
                    win.setFrame(f, display: true)
                }
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError("non utilisé") }

    /// Donne le focus à la liste de fichiers (et non au champ de recherche),
    /// pour que ⌘C / ⌘V / Entrée agissent sur les fichiers.
    func focusFileList() {
        guard let win = window, let root = win.contentView else { return }
        if let table = root.firstTableView() {
            win.makeFirstResponder(table)
        } else {
            win.makeFirstResponder(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.windowClosed()
        AppDelegate.shared.windowClosed(self)
    }

    // Bouton « + » de la barre d'onglets
    override func newWindowForTab(_ sender: Any?) {
        AppDelegate.shared.openWindow(at: model.current, tabbedWith: window)
    }
}

// MARK: - Démarrage automatique (LaunchAgent utilisateur)

@MainActor
enum LoginItem {
    static let label = "io.github.webselect.explorateur"
    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    static var isEnabled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    static func setEnabled(_ on: Bool) {
        if on {
            guard let exe = Bundle.main.executablePath else { return }
            let dict: [String: Any] = [
                "Label": label,
                "ProgramArguments": [exe, "--background"],
                "RunAtLoad": true,
                "ProcessType": "Interactive",
                "LimitLoadToSessionType": "Aqua",
            ]
            try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) {
                try? data.write(to: plistURL, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: plistURL)
        }
    }

    /// Activé automatiquement au premier lancement, pour que ⌘E fonctionne après un redémarrage.
    static func configureOnLaunch() {
        let d = UserDefaults.standard
        if !d.bool(forKey: "loginItemConfigured") {
            setEnabled(true)
            d.set(true, forKey: "loginItemConfigured")
        } else if isEnabled {
            setEnabled(true) // met à jour le chemin si l'app a été déplacée
        }
    }
}

// MARK: - Application

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    static var shared: AppDelegate!

    private var controllers: [ExplorerWindowController] = []
    private var statusItem: NSStatusItem?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var statusNewWindow: NSMenuItem?
    private var quitItems: [NSMenuItem] = []
    private let themeMenu = NSMenu()
    private var cascadePoint = NSPoint.zero
    private var loginMenuItem: NSMenuItem?
    private var licenseStatusItem: NSMenuItem?
    private var updateMenuItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        ThemeStore.shared.apply()
        NSApp.mainMenu = buildMainMenu()
        setupStatusItem()
        setupShortcuts()
        LoginItem.configureOnLaunch()
        _ = Licensing.shared // démarre le compteur d'essai au premier lancement
        Updater.shared.start()
        loginMenuItem?.state = LoginItem.isEnabled ? .on : .off
        if !CommandLine.arguments.contains("--background") {
            openWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if controllers.isEmpty || !flag { openWindow() }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            // Lien de parrainage : explorateur://parrain/CODE
            if url.scheme == "explorateur" {
                if url.host == "theme" { ThemeStore.shared.installFromGallery(url.lastPathComponent); continue }
                if url.host == "parrain" { Licensing.shared.setReferrer(url.lastPathComponent) }
                Licensing.shared.showLicenseWindow()
                continue
            }
            if url.pathExtension.lowercased() == ThemeFile.ext { ThemeStore.shared.install(from: url); continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                openWindow(at: url)
            } else {
                openWindow(at: url.deletingLastPathComponent())
            }
        }
    }

    // MARK: Fenêtres

    func openWindow(at url: URL? = nil, tabbedWith parent: NSWindow? = nil) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        let start = url ?? FileManager.default.homeDirectoryForCurrentUser
        let wc = ExplorerWindowController(model: ExplorerModel(start: start))
        guard let win = wc.window else { return }
        let hadWindows = !controllers.isEmpty
        controllers.append(wc)

        if let parent, parent.windowController is ExplorerWindowController {
            parent.addTabbedWindow(win, ordered: .above)
        } else if !hadWindows {
            win.center()
            cascadePoint = win.cascadeTopLeft(from: .zero)
        } else {
            cascadePoint = win.cascadeTopLeft(from: cascadePoint)
        }
        wc.showWindow(nil)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate()
        // SwiftUI met le focus sur le premier champ texte après la mise en page : on le reprend ensuite
        for delay in [0.05, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak wc] in wc?.focusFileList() }
        }
        Licensing.shared.recordUsage()
        // Essai terminé : rappel (au plus une fois toutes les 5 heures), sans jamais bloquer
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak win] in
            if let win, win.isVisible { Licensing.shared.remindIfNeeded(on: win) }
        }
    }

    func windowClosed(_ wc: ExplorerWindowController) {
        DispatchQueue.main.async {
            self.controllers.removeAll { $0 === wc }
            if self.controllers.isEmpty {
                // Plus de fenêtre : l'app reste en arrière-plan (icône dans la barre des menus) pour écouter ⌘E
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private var activeController: ExplorerWindowController? {
        NSApp.keyWindow?.windowController as? ExplorerWindowController
    }
    private var activeModel: ExplorerModel? { activeController?.model }

    /// Éditeur de texte actif (barre d'adresse, recherche, champ de renommage…)
    private var fieldEditor: NSTextView? {
        NSApp.keyWindow?.firstResponder as? NSTextView
    }

    // MARK: Raccourci global ⌘E (= touche Windows + E sur un clavier PC)

    private func setupShortcuts() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            Task { @MainActor in AppDelegate.shared.openWindow() }
            return noErr
        }, 1, &spec, nil, nil)
        let store = ShortcutStore.shared
        store.registerGlobal = { [weak self] in self?.registerHotKeys($0) ?? noErr }
        store.onChange = { [weak self] in self?.refreshShortcutTexts() }
        store.applyToMenus()
        let status = registerHotKeys(store.combos(ShortcutStore.globalID))
        if status != noErr {
            let alert = NSAlert()
            alert.messageText = String(localized: "Le raccourci \(store.globalDisplay ?? "") n'a pas pu être enregistré")
            alert.informativeText = String(localized: "Une autre application l'utilise peut-être déjà (code \(status)).")
            alert.runModal()
        }
    }

    private func registerHotKeys(_ combos: [KeyCombo]) -> OSStatus {
        hotKeyRefs.forEach { UnregisterEventHotKey($0) }
        hotKeyRefs = []
        var result = noErr
        for (i, combo) in combos.enumerated() {
            guard let code = combo.keyCode else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x4558_5052), id: UInt32(i + 1)) // 'EXPR'
            let status = RegisterEventHotKey(UInt32(code), combo.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref)
            if let ref { hotKeyRefs.append(ref) }
            if status != noErr, result == noErr { result = status }
        }
        return result
    }

    /// Textes et menus qui citent le raccourci global
    private func refreshShortcutTexts() {
        let global = ShortcutStore.shared.combos(ShortcutStore.globalID).first
        statusNewWindow?.keyEquivalent = global?.key ?? ""
        statusNewWindow?.keyEquivalentModifierMask = global?.flags ?? []
        for item in quitItems { item.title = quitTitle }
    }

    private var quitTitle: String {
        if let keys = ShortcutStore.shared.globalDisplay { return String(localized: "Quitter complètement (désactive \(keys))") }
        return String(localized: "Quitter complètement")
    }

    @objc func showShortcuts(_ sender: Any?) { ShortcutsWindow.shared.show() }

    /// Plus aucune fenêtre d'explorateur : l'app quitte le Dock et reste dans la barre des menus
    func hideDockIconIfIdle() {
        if controllers.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: Icône dans la barre des menus

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Explorateur")
        let menu = NSMenu()
        let newWin = NSMenuItem(title: String(localized: "Nouvelle fenêtre"), action: #selector(hotkeyWindow(_:)), keyEquivalent: "")
        newWin.allowsAutomaticKeyEquivalentLocalization = false
        statusNewWindow = newWin
        newWin.target = self
        menu.addItem(newWin)
        menu.addItem(.separator())
        let status = NSMenuItem(title: Licensing.shared.statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        licenseStatusItem = status
        let lic = NSMenuItem(title: String(localized: "Licence…"), action: #selector(showLicense(_:)), keyEquivalent: "")
        lic.target = self
        menu.addItem(lic)
        let keys = NSMenuItem(title: String(localized: "Raccourcis clavier…"), action: #selector(showShortcuts(_:)), keyEquivalent: "")
        keys.target = self
        menu.addItem(keys)
        let update = NSMenuItem(title: "", action: #selector(installUpdate(_:)), keyEquivalent: "")
        update.target = self
        update.isHidden = true
        menu.addItem(update)
        updateMenuItem = update
        menu.addItem(.separator())
        let login = NSMenuItem(title: String(localized: "Ouvrir à l'ouverture de session"), action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        menu.addItem(login)
        loginMenuItem = login
        menu.addItem(.separator())
        let quit = NSMenuItem(title: quitTitle, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        menu.addItem(quit)
        quitItems.append(quit)
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
    }

    /// Le sous-menu Thème suit les thèmes installés
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === themeMenu else { return }
        let store = ThemeStore.shared
        func add(_ title: String, _ action: Selector, _ id: String? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = id
            menu.addItem(item)
        }
        menu.removeAllItems()
        Theme.builtIn.forEach { add($0.title, #selector(chooseTheme(_:)), $0.id) }
        if !store.installed.isEmpty { menu.addItem(.separator()) }
        store.installed.forEach { add($0.title, #selector(chooseTheme(_:)), $0.id) }
        menu.addItem(.separator())
        add(String(localized: "Trouver ou créer des thèmes…"), #selector(findThemes(_:)))
        add(String(localized: "Installer un thème…"), #selector(installTheme(_:)))
        add(String(localized: "Enregistrer ce thème pour le modifier…"), #selector(createTheme(_:)))
        if !store.theme.isBuiltIn { add(String(localized: "Retirer « \(store.theme.name) »"), #selector(removeTheme(_:))) }
    }

    @objc func findThemes(_ sender: Any?) { ThemeStore.shared.openGallery() }
    @objc func installTheme(_ sender: Any?) { ThemeStore.shared.chooseFile() }
    @objc func createTheme(_ sender: Any?) { ThemeStore.shared.createFromCurrent() }
    @objc func removeTheme(_ sender: Any?) { ThemeStore.shared.removeCurrent() }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu !== themeMenu else { return }
        licenseStatusItem?.title = Licensing.shared.statusText
        if let r = Updater.shared.available {
            updateMenuItem?.title = String(localized: "Installer la mise à jour \(r.version)…")
            updateMenuItem?.isHidden = false
            updateMenuItem?.isEnabled = Updater.shared.phase == .idle
        } else {
            updateMenuItem?.isHidden = true
        }
    }

    @objc func installUpdate(_ sender: Any?) { Updater.shared.promptInstall() }
    @objc func checkForUpdates(_ sender: Any?) { Task { await Updater.shared.check(manual: true) } }

    @objc func showLicense(_ sender: Any?) { Licensing.shared.showLicenseWindow() }

    @objc func hotkeyWindow(_ sender: Any?) { openWindow() }

    @objc func toggleLogin(_ sender: NSMenuItem) {
        LoginItem.setEnabled(!LoginItem.isEnabled)
        sender.state = LoginItem.isEnabled ? .on : .off
    }

    // MARK: Menu principal

    private func buildMainMenu() -> NSMenu {
        let main = NSMenu()

        func submenu(_ resource: LocalizedStringResource) -> NSMenu {
            let title = String(localized: resource)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            main.addItem(item)
            return menu
        }

        @discardableResult
        func add(_ menu: NSMenu, _ title: LocalizedStringResource, _ action: Selector?, _ key: String = "",
                 _ mods: NSEvent.ModifierFlags = .command, also: [KeyCombo] = [], plain: Bool = false,
                 id: String? = nil, target: AnyObject? = nil) -> NSMenuItem {
            // Les raccourcis sont posés ensuite par ShortcutStore.applyToMenus, selon les réglages
            let item = NSMenuItem(title: String(localized: title), action: action, keyEquivalent: "")
            item.target = target ?? self
            menu.addItem(item)
            if let action {
                ShortcutStore.shared.declare(ShortcutAction(
                    id: id ?? NSStringFromSelector(action), section: menu.title,
                    defaults: (key.isEmpty ? [] : [KeyCombo(key, mods)]) + also, plain: plain, item: item))
            }
            return item
        }

        let fn = { (code: Int) in String(Character(UnicodeScalar(code)!)) }
        let up = fn(NSUpArrowFunctionKey), left = fn(NSLeftArrowFunctionKey), right = fn(NSRightArrowFunctionKey)
        let backspace = "\u{8}", fwdDelete = fn(NSDeleteFunctionKey)

        // Application
        let appMenu = submenu("Explorateur")
        add(appMenu, "À propos d'Explorateur", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp)
        add(appMenu, "Licence…", #selector(showLicense(_:)))
        add(appMenu, "Raccourcis clavier…", #selector(showShortcuts(_:)), ",")
        add(appMenu, "Rechercher les mises à jour…", #selector(checkForUpdates(_:)))
        appMenu.addItem(.separator())
        let login = add(appMenu, "Ouvrir à l'ouverture de session", #selector(toggleLoginFromMenu(_:)))
        login.state = LoginItem.isEnabled ? .on : .off
        appMenu.addItem(.separator())
        add(appMenu, "Masquer Explorateur", #selector(NSApplication.hide(_:)), "h", target: NSApp)
        appMenu.addItem(.separator())
        add(appMenu, "Fermer toutes les fenêtres", #selector(closeAll(_:)), "q")
        quitItems.append(add(appMenu, "Quitter complètement", #selector(NSApplication.terminate(_:)), "q", [.command, .option], target: NSApp))

        // Fichier
        let file = submenu("Fichier")
        add(file, "Nouvelle fenêtre", #selector(newWindow(_:)), "n")
        add(file, "Nouvel onglet", #selector(newTab(_:)), "t")
        add(file, "Nouveau dossier", #selector(newFolder(_:)), "n", [.command, .shift])
        file.addItem(.separator())
        add(file, "Ouvrir", #selector(openSelection(_:)), "\r", [], also: [KeyCombo(fn(NSDownArrowFunctionKey), .command)], plain: true)
        add(file, "Ouvrir dans une nouvelle fenêtre", #selector(openSelectionNewWindow(_:)))
        file.addItem(.separator())
        add(file, "Renommer", #selector(rename(_:)), fn(NSF2FunctionKey), [], plain: true)
        add(file, "Propriétés", #selector(properties(_:)), "i")
        add(file, "Compresser dans un fichier ZIP", #selector(compress(_:)))
        file.addItem(.separator())
        add(file, "Supprimer", #selector(trash(_:)), fwdDelete, [], also: [KeyCombo(backspace, .command)], plain: true)
        file.addItem(.separator())
        add(file, "Fermer", #selector(NSWindow.performClose(_:)), "w", target: nil as AnyObject?)
            .target = nil

        // Édition
        let edit = submenu("Édition")
        add(edit, "Annuler", Selector(("undo:")), "z").target = nil
        add(edit, "Rétablir", Selector(("redo:")), "z", [.command, .shift]).target = nil
        edit.addItem(.separator())
        add(edit, "Couper", #selector(cutAction(_:)), "x")
        add(edit, "Copier", #selector(copyAction(_:)), "c")
        add(edit, "Coller", #selector(pasteAction(_:)), "v")
        add(edit, "Tout sélectionner", #selector(selectAllAction(_:)), "a")
        edit.addItem(.separator())
        add(edit, "Copier le chemin d'accès", #selector(copyPath(_:)), "c", [.command, .option])

        // Affichage
        let view = submenu("Affichage")
        add(view, "Grandes icônes", #selector(viewIcons(_:)), "1")
        add(view, "Détails", #selector(viewDetails(_:)), "2")
        view.addItem(.separator())
        add(view, "Éléments masqués", #selector(toggleHidden(_:)), ".", [.command, .shift])
        view.addItem(.separator())
        let themeItem = add(view, "Thème", nil)
        themeMenu.title = themeItem.title
        themeMenu.delegate = self
        themeItem.submenu = themeMenu
        view.addItem(.separator())
        add(view, "Actualiser", #selector(refresh(_:)), "r", also: [KeyCombo(fn(NSF5FunctionKey), [])])
        add(view, "Rechercher", #selector(focusSearch(_:)), "f")
        add(view, "Modifier l'adresse", #selector(editAddress(_:)), "l")

        // Aller
        let go = submenu("Aller")
        add(go, "Précédent", #selector(goBack(_:)), "[", also: [KeyCombo(left, .option), KeyCombo(backspace, [])])
        add(go, "Suivant", #selector(goForward(_:)), "]", also: [KeyCombo(right, .option)])
        add(go, "Dossier parent", #selector(goUp(_:)), up, .option, also: [KeyCombo(up, .command)], plain: true)
        go.addItem(.separator())
        add(go, "Bureau", #selector(goDesktop(_:)), "d", [.command, .shift])
        add(go, "Téléchargements", #selector(goDownloads(_:)), "l", [.command, .option])
        add(go, "Documents", #selector(goDocuments(_:)), "o", [.command, .shift])
        add(go, "Dossier personnel", #selector(goHome(_:)), "h", [.command, .shift])
        add(go, "Applications", #selector(goApplications(_:)), "a", [.command, .shift])
        go.addItem(.separator())
        add(go, "Aller au dossier…", #selector(editAddress(_:)), "g", [.command, .shift], id: "goToFolder:")

        // Fenêtre
        let window = submenu("Fenêtre")
        add(window, "Réduire", #selector(NSWindow.performMiniaturize(_:)), "m").target = nil
        add(window, "Zoom", #selector(NSWindow.performZoom(_:))).target = nil
        window.addItem(.separator())
        add(window, "Tout ramener au premier plan", #selector(NSApplication.arrangeInFront(_:)), target: NSApp)
        NSApp.windowsMenu = window

        // Aide
        let help = submenu("Aide")
        add(help, "Signaler un problème…", #selector(Feedback.reportBug(_:)), target: Feedback.shared)
        add(help, "Problèmes connus", #selector(Feedback.showKnownIssues(_:)), target: Feedback.shared)
        help.addItem(.separator())
        add(help, "Envoyer un commentaire…", #selector(Feedback.sendFeedback(_:)), target: Feedback.shared)
        NSApp.helpMenu = help

        return main
    }

    // MARK: Validation des menus

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let editing = fieldEditor != nil
        let m = activeModel
        let action = item.action

        if item.tag == ShortcutStore.plainTag && editing { return false }
        if action == #selector(showShortcuts(_:)) { return true }
        if action == #selector(cutAction(_:)) || action == #selector(copyAction(_:)) {
            if editing { return true }
            return !(m?.selection.isEmpty ?? true)
        }
        if action == #selector(pasteAction(_:)) {
            if editing { return true }
            return m != nil && FileClipboard.shared.hasFiles
        }
        if action == #selector(selectAllAction(_:)) { return editing || m != nil }
        if action == #selector(showLicense(_:)) || action == #selector(checkForUpdates(_:)) { return true }
        if action == #selector(newWindow(_:)) || action == #selector(closeAll(_:)) || action == #selector(toggleLoginFromMenu(_:)) {
            if action == #selector(toggleLoginFromMenu(_:)) { item.state = LoginItem.isEnabled ? .on : .off }
            return true
        }
        if action == #selector(chooseTheme(_:)) {
            item.state = item.representedObject as? String == ThemeStore.shared.theme.id ? .on : .off
            return true
        }
        if item.menu === themeMenu { return true }
        guard let m else { return false }

        switch action {
        case #selector(openSelection(_:)), #selector(trash(_:)), #selector(compress(_:)):
            return !m.selection.isEmpty
        case #selector(openSelectionNewWindow(_:)):
            return m.selectedItems.contains { $0.isFolder }
        case #selector(rename(_:)):
            return m.selection.count == 1
        case #selector(goBack(_:)): return m.canGoBack
        case #selector(goForward(_:)): return m.canGoForward
        case #selector(goUp(_:)): return m.canGoUp
        case #selector(viewIcons(_:)):
            item.state = m.viewMode == .icons ? .on : .off
        case #selector(viewDetails(_:)):
            item.state = m.viewMode == .details ? .on : .off
        case #selector(toggleHidden(_:)):
            item.state = m.showHidden ? .on : .off
        default: break
        }
        return true
    }

    // MARK: Actions

    @objc func toggleLoginFromMenu(_ sender: NSMenuItem) {
        LoginItem.setEnabled(!LoginItem.isEnabled)
        loginMenuItem?.state = LoginItem.isEnabled ? .on : .off
    }

    @objc func closeAll(_ sender: Any?) {
        for c in controllers { c.window?.close() }
    }

    @objc func newWindow(_ sender: Any?) { openWindow(at: activeModel?.current) }
    @objc func newTab(_ sender: Any?) {
        if let m = activeModel { openWindow(at: m.current, tabbedWith: NSApp.keyWindow) } else { openWindow() }
    }
    @objc func newFolder(_ sender: Any?) { activeModel?.newFolder() }
    @objc func openSelection(_ sender: Any?) {
        guard let m = activeModel else { return }
        m.open(m.selection)
    }
    @objc func openSelectionNewWindow(_ sender: Any?) {
        activeModel?.selectedItems.filter(\.isFolder).forEach { openWindow(at: $0.folderURL) }
    }
    @objc func rename(_ sender: Any?) { if let m = activeModel { m.beginRename(m.selectedURLs) } }
    @objc func properties(_ sender: Any?) {
        guard let m = activeModel else { return }
        let sel = m.selectedURLs
        m.showProperties(sel.count == 1 ? sel[0] : m.current)
    }
    @objc func compress(_ sender: Any?) { if let m = activeModel { m.compress(m.selectedURLs) } }
    @objc func trash(_ sender: Any?) { if let m = activeModel { m.trash(m.selectedURLs) } }

    @objc func cutAction(_ sender: Any?) {
        if let fe = fieldEditor { fe.cut(sender); return }
        if let m = activeModel { m.copy(m.selectedURLs, cut: true) }
    }
    @objc func copyAction(_ sender: Any?) {
        if let fe = fieldEditor { fe.copy(sender); return }
        if let m = activeModel { m.copy(m.selectedURLs, cut: false) }
    }
    @objc func pasteAction(_ sender: Any?) {
        if let fe = fieldEditor { fe.paste(sender); return }
        activeModel?.paste()
    }
    @objc func selectAllAction(_ sender: Any?) {
        if let fe = fieldEditor { fe.selectAll(sender); return }
        activeModel?.selectAll()
    }
    @objc func copyPath(_ sender: Any?) {
        guard let m = activeModel else { return }
        let sel = m.selectedURLs
        m.copyPaths(sel.isEmpty ? [m.current] : sel)
    }

    @objc func viewIcons(_ sender: Any?) { activeModel?.viewMode = .icons }
    @objc func viewDetails(_ sender: Any?) { activeModel?.viewMode = .details }
    @objc func chooseTheme(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String, let theme = ThemeStore.shared.all.first(where: { $0.id == id }) { ThemeStore.shared.theme = theme }
    }
    @objc func toggleHidden(_ sender: Any?) { activeModel?.showHidden.toggle() }
    @objc func refresh(_ sender: Any?) { activeModel?.reload() }
    @objc func focusSearch(_ sender: Any?) { activeModel?.searchFocusRequest += 1 }
    @objc func editAddress(_ sender: Any?) { activeModel?.editingAddress = true }

    @objc func goBack(_ sender: Any?) { activeModel?.goBack() }
    @objc func goForward(_ sender: Any?) { activeModel?.goForward() }
    @objc func goUp(_ sender: Any?) { activeModel?.goUp() }

    private func go(_ dir: FileManager.SearchPathDirectory) {
        if let u = FileManager.default.urls(for: dir, in: .userDomainMask).first { activeModel?.navigate(to: u) }
    }
    @objc func goDesktop(_ sender: Any?) { go(.desktopDirectory) }
    @objc func goDownloads(_ sender: Any?) { go(.downloadsDirectory) }
    @objc func goDocuments(_ sender: Any?) { go(.documentDirectory) }
    @objc func goHome(_ sender: Any?) { activeModel?.navigate(to: FileManager.default.homeDirectoryForCurrentUser) }
    @objc func goApplications(_ sender: Any?) { activeModel?.navigate(to: URL(fileURLWithPath: "/Applications")) }
}
