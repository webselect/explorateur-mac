import SwiftUI
import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

// MARK: - Fenêtre principale

struct ExplorerView: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject private var themes = ThemeStore.shared

    var body: some View {
        arrangement
        .background(themes.theme.chrome ?? .clear)
        .tint(themes.theme.tint)
        .environment(\.theme, themes.theme)
        .sheet(item: $model.renaming) { item in
            RenameView(item: item) { newName in model.rename(item, to: newName) }
        }
        .sheet(item: $model.properties) { item in
            PropertiesView(item: item)
        }
        .alert("Explorateur", isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}

// MARK: - Disposition selon le thème

private extension ExplorerView {
    @ViewBuilder var arrangement: some View {
        switch themes.theme.layout {
        case .classic:
            VStack(spacing: 0) {
                AddressRow(model: model)
                Divider()
                CommandBar(model: model)
                Divider()
                HSplitView {
                    sidebar
                    content
                }
                Divider()
                StatusBar(model: model)
            }
        case .mirrored:
            VStack(spacing: 0) {
                AddressRow(model: model)
                Divider()
                HSplitView {
                    content
                    sidebar
                }
                Divider()
                CommandBar(model: model)
                Divider()
                StatusBar(model: model)
            }
        case .fullSidebar:
            HSplitView {
                sidebar
                VStack(spacing: 0) {
                    CommandBar(model: model)
                    Divider()
                    AddressRow(model: model)
                    Divider()
                    content
                    Divider()
                    StatusBar(model: model)
                }
                .frame(minWidth: 600, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            }
        }
    }

    var sidebar: some View {
        SidebarView(model: model)
            .frame(minWidth: 215, idealWidth: 230, maxWidth: 360)
    }

    var content: some View {
        ContentArea(model: model)
            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
    }
}

// MARK: - Bouton de barre d'outils avec survol

struct BarButton: View {
    @Environment(\.theme) private var theme
    let symbol: String
    var title: String? = nil
    let help: String
    var disabled = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: theme.symbol(symbol))
                    .font(.system(size: 13, weight: theme.symbolWeight))
                    .frame(width: 18)
                if let title { Text(title).font(.system(size: 12)) }
            }
            .padding(.horizontal, 7)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 5).fill(hover && !disabled ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hover = $0 }
    }
}

// MARK: - Ligne d'adresse (navigation + chemin + recherche)

struct AddressRow: View {
    @ObservedObject private var keys = ShortcutStore.shared
    @ObservedObject var model: ExplorerModel

    var body: some View {
        HStack(spacing: 4) {
            BarButton(symbol: "arrow.backward", help: keys.hint(String(localized: "Précédent"), #selector(AppDelegate.goBack(_:))), disabled: !model.canGoBack) { model.goBack() }
            BarButton(symbol: "arrow.forward", help: keys.hint(String(localized: "Suivant"), #selector(AppDelegate.goForward(_:))), disabled: !model.canGoForward) { model.goForward() }
            BarButton(symbol: "arrow.up", help: keys.hint(String(localized: "Dossier parent"), #selector(AppDelegate.goUp(_:))), disabled: !model.canGoUp) { model.goUp() }
            BarButton(symbol: "arrow.clockwise", help: keys.hint(String(localized: "Actualiser"), #selector(AppDelegate.refresh(_:)))) { model.reload() }
            AddressBar(model: model)
                .padding(.leading, 4)
            SearchBox(model: model)
                .frame(width: 230)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

struct AddressBar: View {
    @ObservedObject private var keys = ShortcutStore.shared
    @Environment(\.theme) private var theme
    @ObservedObject var model: ExplorerModel
    @State private var text = ""
    @FocusState private var focused: Bool

    private var segments: [(name: String, url: URL)] {
        var result: [(String, URL)] = []
        var url = model.current
        while true {
            result.append((FileItem.displayName(for: url), url))
            if url.path == "/" { break }
            url = url.deletingLastPathComponent()
        }
        return result.reversed()
    }

    private var crumbs: some View {
        HStack(spacing: 0) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, seg in
                if index > 0 {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 3)
                }
                CrumbButton(title: seg.name) { model.navigate(to: seg.url) }
            }
        }
    }

    var body: some View {
        ZStack {
            if model.editingAddress {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($focused)
                    .padding(.horizontal, 8)
                    .onSubmit { model.editingAddress = false; model.goToPath(text) }
                    .onExitCommand { model.editingAddress = false }
                    .onAppear {
                        text = model.current.path
                        DispatchQueue.main.async { focused = true }
                    }
                    .onChange(of: focused) { _, f in if !f { model.editingAddress = false } }
            } else {
                HStack(spacing: 2) {
                    Image(nsImage: IconCache.icon(for: model.current, theme: theme))
                        .resizable()
                        .frame(width: 16, height: 16)
                        .padding(.leading, 6)
                    // Aligné à gauche s'il tient, sinon défilable et calé sur le dossier courant
                    ViewThatFits(in: .horizontal) {
                        crumbs.fixedSize()
                        ScrollView(.horizontal, showsIndicators: false) { crumbs }
                            .defaultScrollAnchor(.trailing)
                    }
                    Spacer(minLength: 30)
                }
                .contentShape(Rectangle())
                .onTapGesture { model.editingAddress = true }
            }
        }
        .frame(height: 28)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill(theme.field))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(model.editingAddress ? theme.accent : Color.secondary.opacity(0.3)))
        .help(keys.hint(String(localized: "Cliquez sur une zone vide pour taper un chemin"), #selector(AppDelegate.editAddress(_:))))
    }
}

struct CrumbButton: View {
    let title: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(hover ? Color.primary.opacity(0.08) : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct SearchBox: View {
    @Environment(\.theme) private var theme
    @ObservedObject var model: ExplorerModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField("Rechercher dans \(FileItem.displayName(for: model.current))", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
                .onSubmit { model.runRecursiveSearch() }
                .onExitCommand { model.searchText = "" }
            if model.isSearching {
                ProgressView().controlSize(.small)
            } else if !model.searchText.isEmpty {
                Button { model.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6).fill(theme.field))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(focused ? theme.accent : Color.secondary.opacity(0.3)))
        .onChange(of: model.searchFocusRequest) { _, _ in focused = true }
    }
}

// MARK: - Barre de commandes (style Windows 11)

struct CommandBar: View {
    @Environment(\.theme) private var theme
    @ObservedObject var model: ExplorerModel
    @ObservedObject private var clipboard = FileClipboard.shared
    @ObservedObject private var keys = ShortcutStore.shared

    var body: some View {
        let sel = model.selectedURLs
        HStack(spacing: 2) {
            Menu {
                Button { model.newFolder() } label: { Label("Dossier", systemImage: "folder.badge.plus") }
                Divider()
                ForEach(NewFileKind.allCases) { kind in
                    Button { model.newFile(kind) } label: { Label(kind.title, systemImage: kind.symbol) }
                }
            } label: {
                Label("Nouveau", systemImage: theme.symbol("plus.circle.fill"))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 6)

            Divider().frame(height: 20).padding(.horizontal, 4)

            BarButton(symbol: "scissors", help: keys.hint(String(localized: "Couper"), #selector(AppDelegate.cutAction(_:))), disabled: sel.isEmpty) { model.copy(sel, cut: true) }
            BarButton(symbol: "doc.on.doc", help: keys.hint(String(localized: "Copier"), #selector(AppDelegate.copyAction(_:))), disabled: sel.isEmpty) { model.copy(sel, cut: false) }
            BarButton(symbol: "doc.on.clipboard", help: keys.hint(String(localized: "Coller"), #selector(AppDelegate.pasteAction(_:))), disabled: !clipboard.hasFiles) { model.paste() }
            BarButton(symbol: "character.cursor.ibeam", help: keys.hint(String(localized: "Renommer"), #selector(AppDelegate.rename(_:))), disabled: sel.count != 1) { model.beginRename(sel) }
            ShareLink(items: sel) {
                Image(systemName: theme.symbol("square.and.arrow.up")).font(.system(size: 13, weight: theme.symbolWeight)).frame(width: 18, height: 28).padding(.horizontal, 7)
            }
            .buttonStyle(.plain)
            .disabled(sel.isEmpty)
            .opacity(sel.isEmpty ? 0.35 : 1)
            .help("Partager")
            .accessibilityLabel("Partager")
            BarButton(symbol: "trash", help: keys.hint(String(localized: "Supprimer"), #selector(AppDelegate.trash(_:))), disabled: sel.isEmpty) { model.trash(sel) }

            Divider().frame(height: 20).padding(.horizontal, 4)

            Menu {
                Picker("Trier par", selection: Binding(get: { model.sortKey }, set: { model.setSort($0, ascending: model.sortAscending) })) {
                    ForEach(SortKey.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Picker("Ordre", selection: Binding(get: { model.sortAscending }, set: { model.setSort(model.sortKey, ascending: $0) })) {
                    Text("Croissant").tag(true)
                    Text("Décroissant").tag(false)
                }
                .pickerStyle(.inline)
            } label: {
                Label("Trier", systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 6)

            Menu {
                Picker("Affichage", selection: $model.viewMode) {
                    Label("Grandes icônes", systemImage: "square.grid.2x2").tag(ViewMode.icons)
                    Label("Détails", systemImage: "list.bullet").tag(ViewMode.details)
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("Éléments masqués", isOn: $model.showHidden)
                Divider()
                ThemePicker()
            } label: {
                Label("Afficher", systemImage: model.viewMode == .details ? "list.bullet" : "square.grid.2x2")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 6)

            Spacer()

            Menu {
                Button("Tout sélectionner") { model.selectAll() }
                Button("Copier le chemin d'accès") { model.copyPaths(sel.isEmpty ? [model.current] : sel) }
                Divider()
                TerminalMenuItems(model: model, dir: model.current)
                Button("Afficher dans le Finder") { model.showInFinder(sel.isEmpty ? [model.current] : sel) }
                Divider()
                Button("Propriétés") { model.showProperties(sel.count == 1 ? sel[0] : model.current) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 8)
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
    }
}

// MARK: - Barre latérale

struct SidebarView: View {
    @Environment(\.theme) private var theme
    @ObservedObject var model: ExplorerModel
    @ObservedObject private var places = Places.shared

    var body: some View {
        List {
            Section {
                ForEach(places.quickAccess) { p in
                    SidebarRow(place: p, model: model, inQuickAccess: true).sidebarInsets()
                }
            } header: {
                // Même si tout a été retiré, un clic droit sur le titre permet de revenir aux emplacements par défaut
                Text("Accès rapide").contextMenu {
                    Button("Rétablir l'accès rapide par défaut") { places.resetQuickAccess() }
                        .disabled(places.isDefaultQuickAccess)
                }
            }
            if !places.cloud.isEmpty {
                Section("Stockage en ligne") {
                    ForEach(places.cloud) { p in
                        SidebarRow(place: p, model: model).sidebarInsets()
                    }
                }
            }
            Section("Ce Mac") {
                ForEach(places.volumeGroups) { g in
                    VolumeGroupRow(group: g, model: model).sidebarInsets()
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(theme.sidebar == nil ? .automatic : .hidden)
        .background(theme.sidebar ?? .clear)
    }
}

private extension View {
    func sidebarInsets() -> some View {
        listRowInsets(EdgeInsets(top: 1, leading: 4, bottom: 1, trailing: 6))
    }
}

/// Icône d'un emplacement : couleurs de macOS, trait fin ou pastille selon le thème.
struct PlaceIcon: View {
    @Environment(\.theme) private var theme
    let place: Place

    var body: some View {
        switch theme.icons?.style {
        case nil:
            Image(systemName: place.symbol)
                .foregroundStyle(place.tint)
                .frame(width: 18)
        case .outline:
            Image(systemName: place.symbol.replacingOccurrences(of: ".fill", with: ""))
                .fontWeight(.light)
                .foregroundStyle(theme.accent)
                .frame(width: 18)
        case .paper:
            let earthy = NSColor(place.tint).usingColorSpace(.sRGB)?.blended(withFraction: 0.5, of: ThemeIcon.shade(theme.icons)) ?? .brown
            Image(systemName: place.symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: earthy)))
        }
    }
}

struct SidebarRow: View {
    @Environment(\.theme) private var theme
    static let height: CGFloat = 26
    let place: Place
    @ObservedObject var model: ExplorerModel
    var group: VolumeGroup? = nil
    var inQuickAccess = false
    @State private var hover = false
    @State private var dropTarget = false

    var body: some View {
        let selected = model.current == place.url
        HStack(spacing: 7) {
            PlaceIcon(place: place)
            Text(place.name)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(height: Self.height)
        .background(
            RoundedRectangle(cornerRadius: 6).fill(
                dropTarget ? theme.accent.opacity(0.25)
                : selected ? Color.primary.opacity(0.11)
                : hover ? Color.primary.opacity(0.05) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { model.navigate(to: place.url) }
        .help(place.url.path)
        .contextMenu {
            Button("Ouvrir dans une nouvelle fenêtre") { model.openInNewWindow(place.url) }
            Button("Ouvrir dans un nouvel onglet") { model.openInNewTab(place.url) }
            TerminalMenuItems(model: model, dir: place.url)
            Divider()
            QuickAccessMenuItems(urls: [place.url], inQuickAccess: inQuickAccess)
            Divider()
            Button("Propriétés") { model.showProperties(place.url) }
            if let group, group.ejectable {
                Divider()
                Button(group.volumes.count > 1 ? "Éjecter le disque (\(group.volumes.count) volumes)" : "Éjecter") {
                    Places.shared.eject(group)
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTarget) { providers in
            model.handleDrop(providers, into: place.url)
        }
    }
}

/// Un disque physique : ses volumes empilés, reliés par une accolade à un seul bouton « Éjecter ».
struct VolumeGroupRow: View {
    let group: VolumeGroup
    @ObservedObject var model: ExplorerModel
    @ObservedObject private var places = Places.shared
    private let spacing: CGFloat = 2

    var body: some View {
        HStack(spacing: 3) {
            VStack(spacing: spacing) {
                ForEach(group.volumes) { SidebarRow(place: $0, model: model, group: group) }
            }
            if group.ejectable {
                if group.volumes.count > 1 {
                    VolumeBracket(count: group.volumes.count, rowHeight: SidebarRow.height, spacing: spacing)
                        .stroke(Color.secondary.opacity(0.5),
                                style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                        .frame(width: 8)
                }
                EjectButton(group: group, busy: places.ejecting.contains(group.id))
            }
        }
    }
}

/// Accolade « ] » qui relie chaque volume du disque au bouton d'éjection.
struct VolumeBracket: Shape {
    let count: Int
    let rowHeight: CGFloat
    let spacing: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let centers = (0..<count).map { CGFloat($0) * (rowHeight + spacing) + rowHeight / 2 }
        guard let first = centers.first, let last = centers.last else { return p }
        let x = rect.maxX - 1
        for c in centers {
            p.move(to: CGPoint(x: rect.minX, y: c))
            p.addLine(to: CGPoint(x: x, y: c))
        }
        p.move(to: CGPoint(x: x, y: first))
        p.addLine(to: CGPoint(x: x, y: last))
        return p
    }
}

struct EjectButton: View {
    let group: VolumeGroup
    let busy: Bool
    @State private var hover = false

    var body: some View {
        if busy {
            ProgressView()
                .controlSize(.small)
                .frame(width: 22, height: 22)
                .help("Éjection en cours…")
        } else {
            Button { Places.shared.eject(group) } label: {
                Image(systemName: "eject.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hover ? Color.primary : Color.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(hover ? Color.primary.opacity(0.1) : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help(group.ejectHelp)
        }
    }
}

// MARK: - Zone de contenu

struct ContentArea: View {
    @Environment(\.theme) private var theme
    @ObservedObject var model: ExplorerModel

    var body: some View {
        Group {
            if let err = model.loadError {
                ContentUnavailableView("Accès impossible", systemImage: "lock.fill", description: Text(err))
            } else if model.displayed.isEmpty && !model.isSearching {
                ContentUnavailableView(
                    model.searchText.isEmpty ? "Ce dossier est vide." : "Aucun élément ne correspond à votre recherche.",
                    systemImage: model.searchText.isEmpty ? "folder" : "magnifyingglass")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .contextMenu { ItemMenu(model: model, targets: []) }
            } else if model.viewMode == .details {
                DetailsView(model: model)
            } else {
                IconsView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.content)
        .coordinateSpace(name: "content")
        // Zone de dépôt (copier / déplacer) et étiquette qui suit le pointeur
        .overlay { FileDropOverlay(model: model) }
        .overlay(alignment: .topLeading) { DragBadge(drag: model.drag) }
        .clipped()
    }
}

struct DetailsView: View {
    @Environment(\.theme) private var theme
    @ObservedObject var model: ExplorerModel

    var body: some View {
        Table(of: FileItem.self, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Nom", value: \.name) { item in
                NameCell(item: item, showPath: model.isSearchMode)
            }
            .width(min: 180, ideal: 320)
            TableColumn("Modifié le", value: \.modified) { item in
                Text(Fmt.date(item.modified)).foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 140)
            TableColumn("Type", value: \.kind) { item in
                Text(item.kind).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 80, ideal: 150)
            TableColumn("Taille", value: \.size) { item in
                Text(Fmt.size(item.size))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 60, ideal: 90)
        } rows: {
            ForEach(model.displayed) { item in
                TableRow(item)
                    .itemProvider { ExplorerModel.dragProvider(for: item.url) }
            }
        }
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(theme.tint == nil ? .automatic : .hidden)
        .contextMenu(forSelectionType: URL.self) { targets in
            ItemMenu(model: model, targets: targets)
        } primaryAction: { targets in
            model.open(targets)
        }
    }
}

struct NameCell: View {
    @Environment(\.theme) private var theme
    let item: FileItem
    var showPath = false
    @ObservedObject private var clipboard = FileClipboard.shared

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: IconCache.icon(for: item.url, theme: theme))
                .resizable()
                .interpolation(.high)
                .frame(width: 16, height: 16)
            Text(item.name).lineLimit(1)
            if showPath {
                Text(item.url.deletingLastPathComponent().path)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
        .opacity(clipboard.cutURLs.contains(item.url) ? 0.45 : 1)
    }
}

struct IconsView: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject private var clipboard = FileClipboard.shared

    var body: some View {
        GeometryReader { geo in
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 124), spacing: 6)], spacing: 8) {
                ForEach(model.displayed) { item in
                    IconCell(item: item, selected: model.selection.contains(item.url))
                        .opacity(clipboard.cutURLs.contains(item.url) ? 0.45 : 1)
                        .onTapGesture(count: 2) { model.openItem(item) }
                        .simultaneousGesture(TapGesture().onEnded { model.click(item, modifiers: NSEvent.modifierFlags) })
                        .contextMenu {
                            ItemMenu(model: model, targets: model.selection.contains(item.url) ? model.selection : [item.url])
                        }
                        .onDrag { ExplorerModel.dragProvider(for: item.url) }
                        .background(GeometryReader { g in
                            Color.clear.preference(key: IconFramesKey.self, value: [item.url: g.frame(in: .named("content"))])
                        })
                }
            }
            .padding(12)
            // Toute la hauteur visible, pour que le vide sous les icônes réponde aux clics
            .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { model.releaseTextFocus(); model.selection = [] }
            .contextMenu { ItemMenu(model: model, targets: []) }
        }
        }
        .onPreferenceChange(IconFramesKey.self) { frames in
            MainActor.assumeIsolated { model.iconFrames = frames }
        }
    }
}

struct IconCell: View {
    @Environment(\.theme) private var theme
    let item: FileItem
    let selected: Bool
    @State private var hover = false

    var body: some View {
        VStack(spacing: 4) {
            Thumbnail(url: item.url, size: 64)
            Text(item.name)
                .font(.system(size: 11))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(6)
        .frame(width: 108, height: 112, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(selected ? theme.accent.opacity(0.25) : (hover ? Color.primary.opacity(0.06) : .clear))
        )
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? theme.accent.opacity(0.6) : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .help(item.name)
    }
}

struct Thumbnail: View {
    @Environment(\.theme) private var theme
    let url: URL
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Image(nsImage: image ?? IconCache.icon(for: url, theme: theme))
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .task(id: url) {
                image = nil
                // Aperçu seulement pour les images, vidéos et PDF ; les autres gardent leur icône
                // (un petit fichier texte donnerait une page blanche invisible sur fond blanc)
                guard let type = UTType(filenameExtension: url.pathExtension),
                      type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .pdf) else { return }
                let req = QLThumbnailGenerator.Request(
                    fileAt: url, size: CGSize(width: size, height: size),
                    scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
                if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
                    image = rep.nsImage
                }
            }
    }
}

// MARK: - Menu contextuel

struct ItemMenu: View {
    let model: ExplorerModel
    let targets: Set<URL>

    var body: some View {
        if targets.isEmpty {
            Button("Nouveau dossier") { model.newFolder() }
            Menu("Nouveau fichier") {
                ForEach(NewFileKind.allCases) { kind in
                    Button { model.newFile(kind) } label: { Label(kind.title, systemImage: kind.symbol) }
                }
            }
            TerminalMenuItems(model: model, dir: model.current)
            Divider()
            Button("Coller") { model.paste() }
                .disabled(!FileClipboard.shared.hasFiles)
            Divider()
            Menu("Affichage") {
                Button("Grandes icônes") { model.viewMode = .icons }
                Button("Détails") { model.viewMode = .details }
                Divider()
                ThemePicker()
            }
            Menu("Trier par") {
                ForEach(SortKey.allCases) { k in
                    Button(k.title) { model.setSort(k, ascending: model.sortKey == k ? !model.sortAscending : true) }
                }
            }
            Button("Actualiser") { model.reload() }
            Divider()
            Button("Afficher dans le Finder") { model.showInFinder([model.current]) }
            Button("Copier le chemin d'accès") { model.copyPaths([model.current]) }
            QuickAccessMenuItems(urls: [model.current])
            Divider()
            Button("Propriétés") { model.showProperties(model.current) }
        } else {
            let list = model.items(for: targets)
            let urls = list.map(\.url)
            Button("Ouvrir") { model.open(targets) }
            if list.count == 1, let it = list.first {
                if it.isFolder {
                    Button("Ouvrir dans une nouvelle fenêtre") { model.openInNewWindow(it.folderURL) }
                    Button("Ouvrir dans un nouvel onglet") { model.openInNewTab(it.folderURL) }
                    TerminalMenuItems(model: model, dir: it.folderURL)
                } else {
                    OpenWithMenu(model: model, url: it.url)
                }
            }
            Divider()
            Button("Couper") { model.copy(urls, cut: true) }
            Button("Copier") { model.copy(urls, cut: false) }
            if list.count == 1, let it = list.first, it.isFolder {
                Button("Coller dans ce dossier") { model.paste(into: it.folderURL) }
                    .disabled(!FileClipboard.shared.hasFiles)
            }
            if list.allSatisfy(\.isFolder) {
                Divider()
                QuickAccessMenuItems(urls: list.map(\.folderURL))
            }
            Divider()
            Button("Compresser dans un fichier ZIP") { model.compress(urls) }
            Button("Copier le chemin d'accès") { model.copyPaths(urls) }
            if list.count == 1 {
                Button("Renommer") { model.beginRename(urls) }
            }
            Button("Supprimer") { model.trash(urls) }
            Divider()
            Button("Afficher dans le Finder") { model.showInFinder(urls) }
            if list.count == 1 {
                Button("Propriétés") { model.showProperties(urls[0]) }
            }
        }
    }
}

/// « Épingler à l'accès rapide » / « Retirer de l'accès rapide » ; dans l'accès rapide lui-même,
/// on peut aussi réordonner les emplacements et revenir à la liste par défaut.
struct QuickAccessMenuItems: View {
    let urls: [URL]
    var inQuickAccess = false
    @ObservedObject private var places = Places.shared

    var body: some View {
        if urls.count == 1, let url = urls.first, places.isPinned(url) {
            Button("Retirer de l'accès rapide") { places.unpin(url) }
            if inQuickAccess {
                Button("Monter") { places.move(url, by: -1) }
                    .disabled(!places.canMove(url, by: -1))
                Button("Descendre") { places.move(url, by: 1) }
                    .disabled(!places.canMove(url, by: 1))
            }
        } else if urls.contains(where: { !places.isPinned($0) }) {
            Button("Épingler à l'accès rapide") { places.pin(urls) }
        }
        if inQuickAccess && !places.isDefaultQuickAccess {
            Button("Rétablir l'accès rapide par défaut") { places.resetQuickAccess() }
        }
    }
}

/// « Ouvrir dans le Terminal » ; si plusieurs terminaux sont installés, un élément par terminal
/// (jusqu'à deux), sinon un sous-menu.
struct TerminalMenuItems: View {
    let model: ExplorerModel
    let dir: URL

    var body: some View {
        let terms = TerminalApp.installed
        if terms.count <= 2 {
            ForEach(terms) { t in
                Button(t.name == "Terminal" ? String(localized: "Ouvrir dans le Terminal") : String(localized: "Ouvrir dans \(t.name)")) {
                    model.openTerminal(at: dir, app: t)
                }
            }
        } else {
            Menu("Ouvrir dans un terminal") {
                ForEach(terms) { t in Button(t.name) { model.openTerminal(at: dir, app: t) } }
            }
        }
    }
}

struct OpenWithMenu: View {
    let model: ExplorerModel
    let url: URL

    var body: some View {
        let def = NSWorkspace.shared.urlForApplication(toOpen: url)
        let others = NSWorkspace.shared.urlsForApplications(toOpen: url).filter { $0 != def }.prefix(15)
        Menu("Ouvrir avec") {
            if let def {
                appButton(def, suffix: String(localized: " (par défaut)"))
                Divider()
            }
            ForEach(Array(others), id: \.self) { appButton($0) }
            Divider()
            Button("Choisir une autre application…") { model.chooseAppAndOpen(url) }
        }
    }

    private func appButton(_ app: URL, suffix: String = "") -> some View {
        Button {
            model.open(url, with: app)
        } label: {
            Label {
                Text(FileManager.default.displayName(atPath: app.path) + suffix)
            } icon: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
            }
        }
    }
}

// MARK: - Barre d'état

struct StatusBar: View {
    @ObservedObject var model: ExplorerModel

    var body: some View {
        let n = model.displayed.count
        let sel = model.selectedItems
        let selSize = sel.filter { !$0.isFolder }.reduce(Int64(0)) { $0 + max($1.size, 0) }
        HStack(spacing: 10) {
            n == 1 ? Text("1 élément") : Text("\(n) éléments")
            if !sel.isEmpty {
                Divider().frame(height: 12)
                sel.count == 1 ? Text("1 élément sélectionné") : Text("\(sel.count) éléments sélectionnés")
                if selSize > 0 { Text(Fmt.size(selSize)) }
            }
            if model.isSearching {
                Divider().frame(height: 12)
                Text("Recherche dans les sous-dossiers…")
            } else if !model.searchText.isEmpty && !model.isSearchMode {
                Divider().frame(height: 12)
                Text("Appuyez sur Entrée pour chercher aussi dans les sous-dossiers").foregroundStyle(.secondary)
            }
            Spacer()
            UpdateBadge()
            ViewToggle(symbol: "list.bullet", active: model.viewMode == .details, help: "Détails") { model.viewMode = .details }
            ViewToggle(symbol: "square.grid.2x2", active: model.viewMode == .icons, help: "Grandes icônes") { model.viewMode = .icons }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .frame(height: 24)
    }
}

struct ViewToggle: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let active: Bool
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .frame(width: 22, height: 18)
                .background(RoundedRectangle(cornerRadius: 4).fill(active ? theme.accent.opacity(0.25) : .clear))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - Feuilles : renommer et propriétés

struct RenameView: View {
    @Environment(\.theme) private var theme
    let item: FileItem
    let onCommit: (String) -> Void
    @State private var name: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(item: FileItem, onCommit: @escaping (String) -> Void) {
        self.item = item
        self.onCommit = onCommit
        _name = State(initialValue: item.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(nsImage: IconCache.icon(for: item.url, theme: theme)).resizable().frame(width: 32, height: 32)
                Text("Renommer").font(.headline)
            }
            TextField("Nom", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(commit)
                .frame(width: 360)
            HStack {
                Spacer()
                Button(String(localized: "action.cancel", defaultValue: "Annuler"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Renommer", action: commit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .onAppear {
            focused = true
            // Comme sous Windows : sélectionner le nom sans l'extension
            let ns = item.name as NSString
            let length = (item.isFolder || ns.pathExtension.isEmpty) ? ns.length : (ns.deletingPathExtension as NSString).length
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                (NSApp.keyWindow?.firstResponder as? NSTextView)?.setSelectedRange(NSRange(location: 0, length: length))
            }
        }
    }

    private func commit() {
        dismiss()
        onCommit(name)
    }
}

struct PropertiesView: View {
    @Environment(\.theme) private var theme
    let item: FileItem
    @Environment(\.dismiss) private var dismiss
    @State private var sizeText = String(localized: "Calcul en cours…")
    @State private var contentsText = ""
    @State private var flag = CancelFlag()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(nsImage: IconCache.icon(for: item.url, theme: theme)).resizable().frame(width: 48, height: 48)
                Text(item.name).font(.title3.bold()).textSelection(.enabled).lineLimit(2)
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                row(String(localized: "Type :"), item.kind)
                row(String(localized: "Emplacement :"), item.url.deletingLastPathComponent().path)
                row(String(localized: "Taille :"), sizeText)
                if item.isFolder || item.isPackage { row(String(localized: "Contenu :"), contentsText) }
                Divider().gridCellColumns(2)
                row(String(localized: "Créé le :"), Fmt.date(item.created))
                row(String(localized: "Modifié le :"), Fmt.date(item.modified))
            }
            HStack {
                Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .task {
            if item.isFolder || item.isPackage {
                let url = item.url, flag = flag
                let stats = await Task.detached(priority: .utility) { FileOps.folderStats(url, flag: flag) }.value
                sizeText = String(localized: "\(Fmt.size(stats.bytes)) (\(stats.bytes.formatted()) octets)")
                contentsText = String(localized: "\(stats.files.formatted()) fichiers, \(stats.folders.formatted()) dossiers")
            } else {
                sizeText = String(localized: "\(Fmt.size(item.size)) (\(item.size.formatted()) octets)")
            }
        }
        .onDisappear { flag.cancelled = true }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).textSelection(.enabled).lineLimit(3)
        }
    }
}
