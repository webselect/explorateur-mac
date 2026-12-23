import AppKit
import SwiftUI
import Carbon.HIToolbox

// Raccourcis clavier modifiables.
// Les actions et leurs raccourcis d'origine sont déclarés par le menu principal (AppDelegate.buildMainMenu).
// Seules les actions modifiées par l'utilisateur sont enregistrées, dans la clé « shortcuts ».

// MARK: - Combinaison de touches

struct KeyCombo: Codable, Equatable {
    var key: String                 // même format que NSMenuItem.keyEquivalent, en minuscules
    var mods: UInt
    var keyCode: UInt16?            // touche physique, exigée par le raccourci global

    static let usedModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    init(_ key: String, _ mods: NSEvent.ModifierFlags, keyCode: UInt16? = nil) {
        self.key = key
        self.mods = mods.intersection(Self.usedModifiers).rawValue
        self.keyCode = keyCode
    }

    /// Combinaison pressée, ou nil pour une touche inutilisable (touche morte…).
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(Self.usedModifiers)
        // Avec ⌘, les claviers non latins donnent la lettre latine, comme pour les menus de macOS
        let base: NSEvent.ModifierFlags = flags.contains(.command) ? .command : []
        // Touches F, flèches, ⌦… : seul charactersIgnoringModifiers donne le code attendu par les menus
        let special = event.charactersIgnoringModifiers.flatMap { s in
            s.unicodeScalars.first.map { (0xF700...0xF8FF).contains($0.value) } == true ? s : nil
        }
        guard var c = special ?? event.characters(byApplyingModifiers: base)?.lowercased(), c.count == 1 else { return nil }
        if c == "\u{7f}" { c = "\u{8}" }
        if c == "\u{3}" { c = "\r" }
        self.init(c, flags, keyCode: event.keyCode)
    }

    static func == (a: KeyCombo, b: KeyCombo) -> Bool { a.key == b.key && a.mods == b.mods }

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: mods) }
    private var code: Int { Int(key.unicodeScalars.first?.value ?? 0) }

    var isFunctionKey: Bool { (NSF1FunctionKey...NSF35FunctionKey).contains(code) }
    var isNavigationKey: Bool { Self.navigation[code] != nil }
    /// Touche qui sert à écrire ou à se déplacer dans un texte : inactive pendant la saisie
    var isEditingKey: Bool { isNavigationKey || ["\r", "\u{8}"].contains(key) || code == NSDeleteFunctionKey }

    private static let navigation: [Int: String] = [
        NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←", NSRightArrowFunctionKey: "→",
        NSHomeFunctionKey: "↖", NSEndFunctionKey: "↘", NSPageUpFunctionKey: "⇞", NSPageDownFunctionKey: "⇟",
    ]

    var display: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        if let n = Self.navigation[code] { return s + n }
        if isFunctionKey { return s + "F\(code - NSF1FunctionKey + 1)" }
        switch key {
        case "\r": return s + "↩"
        case "\u{8}": return s + "⌫"
        default: return s + (code == NSDeleteFunctionKey ? "⌦" : key.uppercased())
        }
    }

    var carbonModifiers: UInt32 {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.shift) { m |= shiftKey }
        return UInt32(m)
    }
}

// MARK: - Actions et réglages

struct ShortcutAction: Identifiable {
    let id: String
    let section: String
    let defaults: [KeyCombo]
    var plain = false               // inactive pendant la saisie de texte
    var item: NSMenuItem?           // nil pour le raccourci global
    var isGlobal: Bool { id == ShortcutStore.globalID }
    @MainActor var title: String { item?.title ?? String(localized: "Nouvelle fenêtre") }
}

@MainActor
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore()
    nonisolated static let globalID = "global"
    /// Tag des éléments de menu désactivés pendant la saisie de texte
    static let plainTag = 1
    private static let key = "shortcuts"

    @Published private var custom: [String: [KeyCombo]]
    @Published private(set) var recording: Slot?
    @Published private(set) var message: String?

    /// Emplacement en cours de saisie : un raccourci à remplacer (index) ou à ajouter (nil)
    struct Slot: Equatable { let id: String; let index: Int? }

    private(set) var actions: [ShortcutAction]
    private var alternates: [String: [NSMenuItem]] = [:]
    private var monitor: Any?
    /// Enregistre les raccourcis globaux auprès de macOS ; renvoie le code d'erreur du premier refus
    var registerGlobal: (([KeyCombo]) -> OSStatus)?
    var onChange: (() -> Void)?

    private init() {
        let data = UserDefaults.standard.data(forKey: Self.key)
        custom = data.flatMap { try? JSONDecoder().decode([String: [KeyCombo]].self, from: $0) } ?? [:]
        actions = [ShortcutAction(id: Self.globalID, section: String(localized: "Partout sur le Mac"),
                                  defaults: [KeyCombo("e", .command, keyCode: UInt16(kVK_ANSI_E))])]
    }

    func declare(_ action: ShortcutAction) { actions.append(action) }

    func combos(_ id: String) -> [KeyCombo] { custom[id] ?? actions.first { $0.id == id }?.defaults ?? [] }
    func isCustom(_ id: String) -> Bool { custom[id] != nil }
    var hasCustom: Bool { !custom.isEmpty }
    var globalDisplay: String? { combos(Self.globalID).first?.display }

    /// « Copier (⌘C) » pour les info-bulles
    func hint(_ title: String, _ action: Selector) -> String {
        let keys = combos(NSStringFromSelector(action)).prefix(2).map(\.display)
        return keys.isEmpty ? title : "\(title) (\(keys.joined(separator: " / ")))"
    }

    // MARK: Application aux menus

    /// Le premier raccourci s'affiche dans le menu ; les autres sont portés par des éléments cachés.
    func applyToMenus() {
        for a in actions {
            guard let item = a.item, let menu = item.menu else { continue }
            alternates[a.id]?.forEach { menu.removeItem($0) }
            alternates[a.id] = nil
            let list = combos(a.id)
            set(list.first, on: item, action: a)
            var at = menu.index(of: item) + 1
            for combo in list.dropFirst() {
                let alt = NSMenuItem(title: item.title, action: item.action, keyEquivalent: "")
                alt.target = item.target
                alt.isHidden = true
                alt.allowsKeyEquivalentWhenHidden = true
                set(combo, on: alt, action: a)
                menu.insertItem(alt, at: at)
                alternates[a.id, default: []].append(alt)
                at += 1
            }
        }
        onChange?()
    }

    private func set(_ combo: KeyCombo?, on item: NSMenuItem, action: ShortcutAction) {
        // Un raccourci choisi par l'utilisateur est pris tel quel ; ceux d'origine s'adaptent au clavier
        item.allowsAutomaticKeyEquivalentLocalization = !isCustom(action.id)
        item.allowsAutomaticKeyEquivalentMirroring = !isCustom(action.id)
        item.keyEquivalent = combo?.key ?? ""
        item.keyEquivalentModifierMask = combo?.flags ?? []
        item.tag = action.plain || combo?.isEditingKey == true ? Self.plainTag : 0
    }

    // MARK: Modification

    private func save(_ new: [String: [KeyCombo]]) {
        let old = custom
        custom = new.filter { id, list in actions.first { $0.id == id }.map { $0.defaults != list } ?? true }
        let status = registerGlobal?(combos(Self.globalID)) ?? noErr
        if status != noErr {
            let refused = combos(Self.globalID).last?.display ?? ""
            custom = old
            _ = registerGlobal?(combos(Self.globalID))
            message = String(localized: "Le raccourci \(refused) n'a pas pu être enregistré")
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(custom), forKey: Self.key)
        applyToMenus()
    }

    func remove(_ id: String, at index: Int) {
        stopRecording()
        message = nil
        var list = combos(id)
        guard list.indices.contains(index) else { return }
        list.remove(at: index)
        var new = custom
        new[id] = list
        save(new)
    }

    /// Rétablit une action. Ses raccourcis d'origine sont repris aux actions qui les utilisent.
    func reset(_ id: String) {
        stopRecording()
        message = nil
        guard let a = actions.first(where: { $0.id == id }) else { return }
        var new = custom
        new[id] = nil
        for combo in a.defaults { take(combo, from: &new, except: id) }
        save(new)
    }

    func resetAll() {
        stopRecording()
        message = nil
        save([:])
    }

    private func take(_ combo: KeyCombo, from new: inout [String: [KeyCombo]], except id: String) {
        for other in actions where other.id != id {
            let list = new[other.id] ?? other.defaults
            if list.contains(combo) { new[other.id] = list.filter { $0 != combo } }
        }
    }

    // MARK: Saisie d'un raccourci

    func startRecording(_ slot: Slot) {
        stopRecording()
        message = nil
        recording = slot
        _ = registerGlobal?([])     // sinon le raccourci global ouvrirait une fenêtre au lieu d'être saisi
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.capture(event) }
            return nil
        }
    }

    func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        _ = registerGlobal?(combos(Self.globalID))
    }

    private func capture(_ event: NSEvent) {
        guard let slot = recording, let action = actions.first(where: { $0.id == slot.id }), !event.isARepeat else { return }
        if event.keyCode == UInt16(kVK_Escape) { stopRecording(); return }
        guard let combo = KeyCombo(event: event) else { message = Self.unusable; return }
        if let problem = problem(combo, for: action) { message = problem; return }
        stopRecording()
        message = nil

        var list = combos(action.id)
        if let i = slot.index, list.indices.contains(i) {
            if list[i] == combo { return }
            list[i] = combo
            // Déjà présent ailleurs dans la même action : on ne le garde qu'une fois
            list = list.enumerated().filter { $0.offset == i || $0.element != combo }.map(\.element)
        } else {
            if list.contains(combo) { return }
            list.append(combo)
        }
        // L'alerte doit s'ouvrir après le traitement de la touche, sinon elle reste vide
        DispatchQueue.main.async { self.assign(list, adding: combo, to: action) }
    }

    private func assign(_ list: [KeyCombo], adding combo: KeyCombo, to action: ShortcutAction) {
        if let other = actions.first(where: { $0.id != action.id && combos($0.id).contains(combo) }) {
            let alert = NSAlert()
            alert.messageText = String(localized: "\(combo.display) est déjà utilisé par « \(other.title) ».")
            alert.informativeText = String(localized: "Remplacer : « \(other.title) » perdra ce raccourci.")
            alert.addButton(withTitle: String(localized: "Remplacer"))
            alert.addButton(withTitle: String(localized: "action.cancel", defaultValue: "Annuler")).keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        var new = custom
        new[action.id] = list
        take(combo, from: &new, except: action.id)
        save(new)
    }

    private static var unusable: String { String(localized: "Cette combinaison ne peut pas être utilisée ici. Essayez-en une autre.") }

    private func problem(_ combo: KeyCombo, for action: ShortcutAction) -> String? {
        if [" ", "\t", "\u{19}"].contains(combo.key) { return Self.unusable }
        // Les commandes gérées par macOS (Fermer, Annuler…) restent actives pendant la saisie de texte
        let ours = !action.isGlobal && action.item?.target === AppDelegate.shared
        if !combo.isFunctionKey, combo.flags.isDisjoint(with: [.command, .control]) {
            let allowed = ours && combo.isEditingKey && (!combo.isNavigationKey || combo.flags.contains(.option))
            if !allowed { return String(localized: "Ajoutez ⌘ ou ⌃ à cette touche.") }
        }
        if !ours, combo.isEditingKey { return Self.unusable }
        // ⌘C, ⌘V… pris partout sur le Mac empêcheraient de travailler dans les autres apps
        if action.isGlobal, combo.flags == .command, "acvxzqwshfnopt".contains(combo.key) { return Self.unusable }
        if let menu = NSApp.mainMenu, usedByMacOS(combo, in: menu) { return Self.unusable }
        return nil
    }

    /// Éléments que macOS ajoute lui-même à nos menus (plein écran, emoji…)
    private func usedByMacOS(_ combo: KeyCombo, in menu: NSMenu) -> Bool {
        menu.items.contains { item in
            if let sub = item.submenu { return usedByMacOS(combo, in: sub) }
            guard !item.keyEquivalent.isEmpty,
                  KeyCombo(item.keyEquivalent, item.keyEquivalentModifierMask) == combo else { return false }
            return !actions.contains { $0.item === item } && !alternates.values.joined().contains { $0 === item }
        }
    }
}

// MARK: - Fenêtre « Raccourcis clavier »

@MainActor
final class ShortcutsWindow: NSObject, NSWindowDelegate {
    static let shared = ShortcutsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: ShortcutsView())
            host.sizingOptions = []
            let w = NSWindow(contentViewController: host)
            w.title = String(localized: "Raccourcis clavier")
            w.styleMask = [.titled, .closable, .resizable]
            w.isReleasedWhenClosed = false
            w.isRestorable = false
            w.setContentSize(NSSize(width: 560, height: 600))
            w.contentMinSize = NSSize(width: 460, height: 320)
            w.delegate = self
            w.center()
            window = w
        }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowDidResignKey(_ notification: Notification) { ShortcutStore.shared.stopRecording() }
    func windowWillClose(_ notification: Notification) {
        ShortcutStore.shared.stopRecording()
        AppDelegate.shared.hideDockIconIfIdle()
    }
}

struct ShortcutsView: View {
    @ObservedObject private var store = ShortcutStore.shared

    private var sections: [String] {
        store.actions.reduce(into: []) { if !$0.contains($1.section) { $0.append($1.section) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Cliquez sur un raccourci pour le changer, ou sur + pour en ajouter un.")
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            List {
                ForEach(sections, id: \.self) { section in
                    Section(section) {
                        ForEach(store.actions.filter { $0.section == section }) { ShortcutRow(action: $0) }
                    }
                }
            }
            Divider()
            HStack {
                if let message = store.message {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Tout rétablir") { store.resetAll() }.disabled(!store.hasCustom)
            }
            .padding(12)
        }
    }
}

private struct ShortcutRow: View {
    let action: ShortcutAction
    @ObservedObject private var store = ShortcutStore.shared

    var body: some View {
        let combos = store.combos(action.id)
        HStack(spacing: 6) {
            Text(action.title)
            Spacer()
            ForEach(Array(combos.enumerated()), id: \.offset) { i, combo in
                if store.recording == .init(id: action.id, index: i) {
                    recorder
                } else {
                    HStack(spacing: 4) {
                        Button { store.startRecording(.init(id: action.id, index: i)) } label: {
                            Text(combo.display).font(.system(size: 12, weight: .medium)).environment(\.layoutDirection, .leftToRight)
                        }
                        .help("Changer ce raccourci")
                        Button { store.remove(action.id, at: i) } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                        }
                        .help("Retirer ce raccourci")
                        .accessibilityLabel(Text("Retirer ce raccourci"))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                }
            }
            if store.recording == .init(id: action.id, index: nil) {
                recorder
            } else {
                Button { store.startRecording(.init(id: action.id, index: nil)) } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("Ajouter un raccourci")
                    .accessibilityLabel(Text("Ajouter un raccourci"))
            }
            Button { store.reset(action.id) } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless)
                .help("Rétablir le raccourci d'origine")
                .accessibilityLabel(Text("Rétablir le raccourci d'origine"))
                .opacity(store.isCustom(action.id) ? 1 : 0)
                .disabled(!store.isCustom(action.id))
        }
        .padding(.vertical, 2)
    }

    private var recorder: some View {
        Button { store.stopRecording() } label: {
            Text("Appuyez sur les touches…").font(.system(size: 12))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).stroke(Color.accentColor, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
}
