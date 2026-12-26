import SwiftUI
import UniformTypeIdentifiers

struct NamePrompt: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let initial: String
    let confirmTitle: String
    let action: (String) -> Void
}

@MainActor
struct FilePaneView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var session: ConnectionSession
    let side: BrowserModel.Side

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var access: AccessManager

    @State private var pathText = ""
    @State private var namePrompt: NamePrompt?
    @State private var deleteTargets: [FileItem] = []
    @State private var showDeleteConfirm = false
    @State private var dropTargeted = false
    @StateObject private var clicks = PaneClicks()
    @State private var wentUpAt = Date.distantPast
    @State private var grantedPath: String?

    private var isRemote: Bool { side == .remote }
    private var bookmarkScope: String {
        isRemote ? (session.site?.bookmarkKey ?? "remote") : BookmarkStore.localScope
    }
    private var isUsable: Bool { !isRemote || session.isConnected }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ZStack {
                if !isUsable {
                    placeholder
                } else if model.accessDenied {
                    accessView
                } else {
                    table
                }
                if model.isLoading {
                    VStack {
                        HStack { Spacer(); ProgressView().controlSize(.small).padding(8) }
                        Spacer()
                    }
                }
            }
            if let message = model.errorMessage, !model.accessDenied {
                errorBanner(message)
            }
            Divider()
            footer
        }
        .onAppear {
            pathText = model.path
            clicks.start(selection: { model.selection }, action: handleClick)
        }
        .onDisappear { clicks.stop() }
        .onChange(of: model.path) {
            pathText = model.path
            clicks.cancel()
        }
        .sheet(item: $namePrompt) { prompt in NamePromptView(prompt: prompt) }
        .confirmationDialog(deleteTitle, isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button(isRemote ? String(localized: "Eliminar") : String(localized: "Mover a la Papelera"), role: .destructive) { model.delete(deleteTargets) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(isRemote ? String(localized: "Esta acción no se puede deshacer.") : String(localized: "Podrás recuperarlos desde la Papelera."))
        }
    }

    // MARK: Cabecera

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: isRemote ? "network" : "internaldrive")
                Text(isRemote ? (session.site?.displayName ?? String(localized: "Servidor remoto")) : String(localized: "Este Mac"))
                    .font(.headline)
                Spacer()
                BookmarksMenu(scope: bookmarkScope, currentPath: model.path, isEnabled: isUsable) { model.navigate(to: $0) }
                if !isRemote { locationsMenu }
            }
            HStack(spacing: 4) {
                Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(model.backStack.isEmpty || !isUsable)
                    .help("Atrás")
                Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(model.forwardStack.isEmpty || !isUsable)
                    .help("Adelante")
                Button { model.goUp() } label: { Image(systemName: "arrow.up") }
                    .disabled(!isUsable)
                    .help("Carpeta superior")
                Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(!isUsable)
                    .help("Actualizar")
                TextField("Ruta", text: $pathText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .onSubmit(goToTypedPath)
                    .disabled(!isUsable)
                TextField("Filtrar", text: $model.filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Toggle(isOn: $settings.showHiddenFiles) {
                    Image(systemName: settings.showHiddenFiles ? "eye" : "eye.slash")
                }
                .toggleStyle(.button)
                .help("Mostrar archivos ocultos")
            }
            .buttonStyle(.borderless)
        }
        .padding(8)
    }

    private var locationsMenu: some View {
        Menu {
            let home = AccessManager.realHome
            Button("Carpeta personal") { model.navigate(to: home.path) }
            Button("Escritorio") { model.navigate(to: home.appendingPathComponent("Desktop").path) }
            Button("Documentos") { model.navigate(to: home.appendingPathComponent("Documents").path) }
            Button("Descargas") { model.navigate(to: home.appendingPathComponent("Downloads").path) }
            Button("Volúmenes") { model.navigate(to: "/Volumes") }
            if !access.grantedFolders.isEmpty {
                Divider()
                ForEach(access.grantedFolders, id: \.path) { url in
                    Button(url.lastPathComponent) { model.navigate(to: url.path) }
                }
            }
            Divider()
            Button("Conceder acceso a otra carpeta…") {
                if let url = access.requestAccess() { model.navigate(to: url.path) }
            }
        } label: {
            Image(systemName: "folder.badge.gearshape")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Ubicaciones")
    }

    private func goToTypedPath() {
        if isRemote {
            model.navigate(to: RPath.normalize(pathText))
        } else {
            var p = pathText.trimmingCharacters(in: .whitespaces)
            if p.hasPrefix("~") { p = AccessManager.realHome.path + p.dropFirst() }
            model.navigate(to: URL(fileURLWithPath: p).standardizedFileURL.path)
        }
    }

    // MARK: Tabla

    private var table: some View {
        Table(of: FileItem.self, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Nombre", value: \.name, comparator: .localizedStandard) { item in
                HStack(spacing: 6) {
                    Image(nsImage: FileIcons.icon(for: item))
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    if item.isSymlink {
                        Image(systemName: "arrow.turn.up.right").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .onHover { inside in
                    if inside { clicks.hovered = item.id } else if clicks.hovered == item.id { clicks.hovered = nil }
                }
            }
            TableColumn("Tamaño", value: \.size) { item in
                Text(item.isDirectory ? "" : Format.bytes(item.size))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 80)
            TableColumn("Modificado", value: \.modifiedKey) { item in
                Text(item.modified.map { Format.dateFormatter.string(from: $0) } ?? "")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .width(min: 110, ideal: 140)
            TableColumn("Permisos", value: \.permissionsKey) { item in
                Text(item.permissions ?? "")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 80)
        } rows: {
            // Fila ".." siempre arriba, sin ordenar, filtrar ni arrastrar.
            ForEach(parentRows) { item in
                TableRow(item)
            }
            ForEach(model.visibleItems(showHidden: settings.showHiddenFiles)) { item in
                TableRow(item)
                    .itemProvider { dragProvider(for: item) }
            }
        }
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            primaryAction(ids)
        }
        // Atajos de teclado de los paneles (configurables en Ajustes > Atajos; por defecto como en FileZilla).
        .onKeyPress(phases: .down) { press in
            guard let combo = Shortcut.from(press), let action = ShortcutStore.shared.paneAction(for: combo) else { return .ignored }
            return performPaneAction(action)
        }
        // En macOS, la tabla convierte ⌫ y ⌦ en una orden de "borrar" que no siempre llega como pulsación de tecla.
        // Se lee la tecla real del evento y se resuelve con el mismo atajo configurable (⌫ = carpeta anterior, ⌦ = eliminar).
        .onDeleteCommand {
            guard let event = NSApp.currentEvent, event.type == .keyDown,
                  let combo = Shortcut.from(event), let action = ShortcutStore.shared.paneAction(for: combo) else { return }
            _ = performPaneAction(action)
        }
        .onDrop(of: acceptedDropTypes, isTargeted: $dropTargeted, perform: handleDrop)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(2)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: Carpeta superior y renombrar con un segundo clic

    private static let parentID = ".."

    private var parentRows: [FileItem] {
        let parent = isRemote ? RPath.parent(model.path) : URL(fileURLWithPath: model.path).deletingLastPathComponent().path
        guard parent != model.path else { return [] }
        // Su ruta es ".." para que no coincida con ningún archivo real; no está en model.items,
        // así que no se puede borrar, renombrar ni transferir.
        return [FileItem(name: "..", path: Self.parentID, isDirectory: true)]
    }

    private func goToParent() {
        wentUpAt = Date()
        model.goUp()
    }

    private func handleClick(_ id: FileItem.ID) {
        if id == Self.parentID {
            goToParent()
        } else if namePrompt == nil, model.selection == [id],
                  let item = model.items.first(where: { $0.id == id }), item.isDirectory {
            promptRename(item)
        }
    }

    // MARK: Menú contextual y acciones

    @ViewBuilder
    private func contextMenu(for ids: Set<FileItem.ID>) -> some View {
        let items = model.items.filter { ids.contains($0.id) }
        if !items.isEmpty {
            if isRemote {
                Button("Descargar", systemImage: "arrow.down.circle") { session.download(items) }
            } else {
                Button("Subir", systemImage: "arrow.up.circle") {
                    session.upload(items.map { URL(fileURLWithPath: $0.path) })
                }
                .disabled(!session.isConnected)
            }
            if items.count == 1, let item = items.first {
                if item.isDirectory { Button("Abrir", systemImage: "folder") { model.open(item) } }
                if !item.isDirectory {
                    Button("Vista previa", systemImage: "eye") { session.preview(item, isRemote: isRemote) }
                }
                if isRemote && !item.isDirectory {
                    Button("Editar", systemImage: "square.and.pencil") { session.editRemote(item, chooseApp: false) }
                    if let orbita = EditorApps.orbita {
                        Button("Editar con Órbita", systemImage: "square.and.pencil") { session.editRemote(item, chooseApp: false, appURL: orbita) }
                    }
                    Button("Editar con…", systemImage: "square.and.pencil") { session.editRemote(item, chooseApp: true) }
                }
                Button("Renombrar…", systemImage: "pencil") { promptRename(item) }
            }
            if isRemote {
                Button("Permisos…", systemImage: "lock") { session.permissionsRequest = PermissionsRequest(items: items) }
            }
            Button("Copiar ruta", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
            }
            if !isRemote, let item = items.first {
                Button("Mostrar en Finder", systemImage: "magnifyingglass") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                }
            }
            Divider()
        }
        Button("Nueva carpeta…", systemImage: "folder.badge.plus") { promptNewFolder() }
        Button("Actualizar", systemImage: "arrow.clockwise") { model.reload() }
        if !items.isEmpty {
            Divider()
            Button(isRemote ? String(localized: "Eliminar…") : String(localized: "Mover a la Papelera…"), systemImage: "trash", role: .destructive) {
                confirmDelete(items)
            }
        }
    }

    private func performPaneAction(_ action: ShortcutAction) -> KeyPress.Result {
        let selected = model.selectedItems()
        switch action {
        case .parentFolder:
            model.goUp()
        case .deleteSelection, .deleteSelectionAlt:
            guard !selected.isEmpty else { return .ignored }
            confirmDelete(selected)
        case .rename:
            guard selected.count == 1, let item = selected.first else { return .ignored }
            promptRename(item)
        case .editRemote:
            guard isRemote, selected.count == 1, let item = selected.first, !item.isDirectory else { return .ignored }
            session.editRemote(item, chooseApp: false)
        case .reloadPane:
            model.reload()
        case .openOrTransfer:
            guard !model.selection.isEmpty else { return .ignored }
            primaryAction(model.selection)
        case .preview:
            guard selected.count == 1, let item = selected.first, !item.isDirectory else { return .ignored }
            session.preview(item, isRemote: isRemote)
        default:
            return .ignored
        }
        return .handled
    }

    private func primaryAction(_ ids: Set<FileItem.ID>) {
        clicks.cancel()
        if ids.contains(Self.parentID) {
            // El primer clic de un doble clic ya ha subido: no subir dos niveles.
            if Date().timeIntervalSince(wentUpAt) > NSEvent.doubleClickInterval { goToParent() }
            return
        }
        let items = model.items.filter { ids.contains($0.id) }
        guard let first = items.first else { return }
        if items.count == 1 && (first.isDirectory || first.isSymlink) {
            model.open(first)
            return
        }
        let files = items.filter { !$0.isDirectory }
        if isRemote {
            session.download(items)
        } else if session.isConnected {
            session.upload(items.map { URL(fileURLWithPath: $0.path) })
        } else if let f = files.first {
            NSWorkspace.shared.open(URL(fileURLWithPath: f.path))
        }
    }

    private func promptNewFolder() {
        namePrompt = NamePrompt(title: String(localized: "Nueva carpeta"), message: String(localized: "Nombre de la carpeta"), initial: "",
                                confirmTitle: String(localized: "Crear")) { model.makeFolder(named: $0) }
    }

    private func promptRename(_ item: FileItem) {
        namePrompt = NamePrompt(title: String(localized: "Renombrar"), message: String(localized: "Nuevo nombre para «\(item.name)»"), initial: item.name,
                                confirmTitle: String(localized: "Renombrar")) { model.rename(item, to: $0) }
    }

    private var deleteTitle: String {
        let n = deleteTargets.count
        let name = deleteTargets.first?.name ?? ""
        if isRemote {
            return n == 1 ? String(localized: "¿Eliminar «\(name)» del servidor?") : String(localized: "¿Eliminar \(n) elementos del servidor?")
        }
        return n == 1 ? String(localized: "¿Mover «\(name)» a la Papelera?") : String(localized: "¿Mover \(n) elementos a la Papelera?")
    }

    private func confirmDelete(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        deleteTargets = items
        if settings.confirmDelete {
            showDeleteConfirm = true
        } else {
            model.delete(items)
        }
    }

    // MARK: Arrastrar y soltar

    private var acceptedDropTypes: [UTType] {
        isRemote
            ? [.fileURL, UTType(exportedAs: DragState.localType)]
            : [UTType(exportedAs: DragState.remoteType)]
    }

    private func dragProvider(for item: FileItem) -> NSItemProvider? {
        // Si la fila arrastrada forma parte de la selección, se arrastra toda la selección.
        let dragged = model.selection.contains(item.id) ? model.selectedItems() : [item]
        let provider: NSItemProvider
        let marker: String
        if isRemote {
            DragState.remoteItems = dragged
            DragState.localURLs = []
            provider = NSItemProvider()
            marker = DragState.remoteType
        } else {
            DragState.localURLs = dragged.map { URL(fileURLWithPath: $0.path) }
            DragState.remoteItems = []
            provider = NSItemProvider(object: URL(fileURLWithPath: item.path) as NSURL)
            marker = DragState.localType
        }
        provider.registerDataRepresentation(forTypeIdentifier: marker, visibility: .ownProcess) { completion in
            completion(Data(), nil)
            return nil
        }
        return provider
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        if isRemote {
            guard session.isConnected else { return false }
            if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(DragState.localType) }),
               !DragState.localURLs.isEmpty {
                let urls = DragState.localURLs
                DragState.clear()
                session.upload(urls)
                return true
            }
            // Arrastre desde Finder
            let group = DispatchGroup()
            let lock = NSLock()
            var urls: [URL] = []
            for provider in providers where provider.canLoadObject(ofClass: URL.self) {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { lock.lock(); urls.append(url); lock.unlock() }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                if !urls.isEmpty { session.upload(urls) }
            }
            return true
        } else {
            guard providers.contains(where: { $0.hasItemConformingToTypeIdentifier(DragState.remoteType) }),
                  !DragState.remoteItems.isEmpty else { return false }
            let items = DragState.remoteItems
            DragState.clear()
            session.download(items)
            return true
        }
    }

    // MARK: Estados vacíos

    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: session.state == .connecting ? "arrow.triangle.2.circlepath" : "network.slash")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            switch session.state {
            case .connecting:
                Text("Conectando…")
            case .failed(let message):
                Text("No se pudo conectar").font(.headline)
                Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 320)
            default:
                Text("Sin conexión").font(.headline)
                Text("Rellena la barra superior o elige un sitio guardado.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Carpetas por encima de la personal (/, /Users): el sandbox puede seguir negándolas aunque se elijan.
    private var isAboveHome: Bool {
        AccessManager.realHome.path.hasPrefix(model.path == "/" ? "/" : model.path + "/")
    }

    private var accessView: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.shield").font(.system(size: 34)).foregroundStyle(.secondary)
            Text("ZarpaFTP necesita tu permiso para ver esta carpeta").font(.headline)
            Text(isAboveHome
                 ? String(localized: "Está por encima de tu carpeta personal. Entra en tu carpeta personal para ver tus archivos.")
                 : String(localized: "macOS protege tus archivos. Concede acceso una vez y ZarpaFTP lo recordará."))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            // Sin este aviso, si macOS la sigue negando parece que el botón no hace nada.
            if grantedPath == model.path {
                Text("macOS sigue sin permitir abrir esta carpeta. Prueba con una que esté dentro.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }
            if isAboveHome {
                Button("Ir a mi carpeta personal") { model.navigate(to: AccessManager.realHome.path) }
                    .buttonStyle(.borderedProminent)
                Button("Conceder acceso…") { grantAccess() }
            } else {
                Button("Conceder acceso…") { grantAccess() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func grantAccess() {
        // Desde / o /Users el selector se abre en la carpeta personal, que sí se puede conceder.
        let start = isAboveHome ? AccessManager.realHome : URL(fileURLWithPath: model.path)
        if let url = access.requestAccess(startingAt: start) {
            grantedPath = url.path
            model.navigate(to: url.path)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).lineLimit(2).font(.caption)
            Spacer()
            Button { model.errorMessage = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.orange.opacity(0.12))
    }

    private var footer: some View {
        let visible = model.visibleItems(showHidden: settings.showHiddenFiles)
        let selected = model.selectedItems()
        return HStack {
            Text("\(visible.count) elementos")
            if !selected.isEmpty {
                let bytes = selected.filter { !$0.isDirectory }.reduce(Int64(0)) { $0 + $1.size }
                Text("· \(selected.count) seleccionados")
                if bytes > 0 { Text(verbatim: "(\(Format.bytes(bytes)))") }
            }
            Spacer()
            if isUsable {
                Button { promptNewFolder() } label: { Image(systemName: "folder.badge.plus") }
                    .buttonStyle(.borderless)
                    .help("Nueva carpeta")
                if isRemote {
                    Button { session.download(model.selectedItems()) } label: {
                        Label("Descargar", systemImage: "arrow.down.circle")
                    }
                    .disabled(selected.isEmpty)
                } else {
                    Button { session.uploadSelected() } label: {
                        Label("Subir", systemImage: "arrow.up.circle")
                    }
                    .disabled(selected.isEmpty || !session.isConnected)
                }
            }
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }
}

// MARK: - Clics en el nombre

/// Sigue los clics sobre los nombres de un panel sin consumirlos, para no estorbar a la selección,
/// el doble clic ni el arrastre de la tabla. Un clic en ".." sube; un segundo clic (no doble) en
/// una carpeta ya seleccionada la renombra, como en Finder.
@MainActor
private final class PaneClicks: ObservableObject {
    var hovered: String?
    private var armed: String?
    private var downAt = NSPoint.zero
    private var pending: Task<Void, Never>?
    private var monitor: Any?
    private var selection: @MainActor () -> Set<String> = { [] }
    private var action: @MainActor (String) -> Void = { _ in }

    func start(selection: @escaping @MainActor () -> Set<String>, action: @escaping @MainActor (String) -> Void) {
        self.selection = selection
        self.action = action
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .rightMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }

    func stop() {
        cancel()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    func cancel() {
        pending?.cancel()
        pending = nil
        armed = nil
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            // Se ejecuta antes de que la tabla cambie la selección.
            cancel()
            let plain = event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty
            guard plain, event.clickCount == 1, event.window?.isKeyWindow == true, let id = hovered,
                  id == ".." || selection() == [id] else { return }
            armed = id
            downAt = event.locationInWindow
        case .leftMouseUp:
            guard let id = armed, hovered == id,
                  hypot(event.locationInWindow.x - downAt.x, event.locationInWindow.y - downAt.y) < 4 else { return }
            armed = nil
            // ".." responde enseguida; renombrar espera por si era un doble clic (que abre la carpeta).
            let delay = id == ".." ? 0 : NSEvent.doubleClickInterval
            pending = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.action(id)
            }
        default:
            cancel()
        }
    }
}

// MARK: - Diálogo de nombre

struct NamePromptView: View {
    let prompt: NamePrompt
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt.title).font(.headline)
            Text(prompt.message).foregroundStyle(.secondary)
            TextField("Nombre", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(confirm)
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(prompt.confirmTitle, action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(invalid)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { text = prompt.initial }
    }

    private var invalid: Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t.contains("/") || t.contains("\n") || t.contains("\r")
    }

    private func confirm() {
        guard !invalid else { return }
        prompt.action(text.trimmingCharacters(in: .whitespaces))
        dismiss()
    }
}
