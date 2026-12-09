import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct SiteManagerView: View {
    @EnvironmentObject private var store: SiteStore
    @Environment(\.dismiss) private var dismiss
    var onConnect: (Site) -> Void

    @State private var selectedID: Site.ID?
    @State private var draft = Site()
    @State private var password = ""
    @State private var passphrase = ""
    @State private var importMessage: String?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 220)
            Divider()
            detail
        }
        .frame(width: 760, height: 520)
        .onAppear {
            if let first = store.sites.first { select(first.id) }
        }
    }

    // MARK: Lista

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: Binding(get: { selectedID }, set: { if let id = $0 { select(id) } })) {
                ForEach(store.sites) { site in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(site.displayName)
                        Text("\(site.protocolType == .sftp ? "SFTP" : "FTP") · \(site.host)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .tag(site.id)
                    .contextMenu {
                        Button("Duplicar") { let c = store.duplicate(site); select(c.id) }
                        Button("Eliminar", role: .destructive) { delete(site) }
                    }
                }
            }
            Divider()
            HStack(spacing: 4) {
                Button { newSite() } label: { Image(systemName: "plus") }.help("Nuevo sitio")
                Button {
                    if let site = store.sites.first(where: { $0.id == selectedID }) { delete(site) }
                } label: { Image(systemName: "minus") }
                    .disabled(selectedID == nil)
                    .help("Eliminar sitio")
                Spacer()
                Menu {
                    Button("Importar desde FileZilla…") { importFileZilla() }
                } label: { Image(systemName: "square.and.arrow.down") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Importar")
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
    }

    // MARK: Formulario

    @ViewBuilder
    private var detail: some View {
        if selectedID == nil {
            VStack(spacing: 10) {
                Image(systemName: "server.rack").font(.system(size: 34)).foregroundStyle(.secondary)
                Text("Crea un sitio con el botón +").foregroundStyle(.secondary)
                if let importMessage { Text(importMessage).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                Form {
                    Section("General") {
                        TextField("Nombre", text: $draft.name)
                        Picker("Protocolo", selection: $draft.protocolType) {
                            ForEach(SiteProtocol.allCases) { Text($0.title).tag($0) }
                        }
                        .onChange(of: draft.protocolType) { old, new in
                            if draft.port == old.defaultPort { draft.port = new.defaultPort }
                            if new != .sftp { draft.auth = .password }
                        }
                        TextField("Servidor", text: $draft.host)
                        TextField("Puerto", value: $draft.port, format: .number.grouping(.never))
                    }
                    Section("Acceso") {
                        TextField("Usuario", text: $draft.username)
                        if draft.protocolType == .sftp {
                            Picker("Autenticación", selection: $draft.auth) {
                                ForEach(AuthMethod.allCases) { Text($0.title).tag($0) }
                            }
                        }
                        if draft.auth == .password {
                            SecureField("Contraseña", text: $password)
                            Toggle("Guardar contraseña en el Llavero", isOn: $draft.savePassword)
                        } else {
                            HStack {
                                Text(draft.keyDisplayName ?? "Ninguna clave seleccionada")
                                    .foregroundStyle(draft.keyDisplayName == nil ? .secondary : .primary)
                                Spacer()
                                Button("Elegir clave…") { chooseKey() }
                            }
                            SecureField("Frase de paso (si la clave está cifrada)", text: $passphrase)
                        }
                    }
                    Section("Opciones") {
                        TextField("Carpeta remota inicial", text: $draft.initialRemotePath, prompt: Text("Opcional, p. ej. /var/www"))
                        if draft.protocolType == .auto || draft.protocolType == .ftpsExplicit || draft.protocolType == .ftpsImplicit {
                            Toggle("Aceptar certificados no válidos", isOn: $draft.acceptInvalidCertificates)
                        }
                        if draft.protocolType == .auto {
                            Label("Prueba SFTP, FTPS y por último FTP hasta que alguno conecte. Deja el puerto en 0 para usar los habituales.",
                                  systemImage: "wand.and.stars")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if draft.protocolType == .ftp {
                            Label("FTP no cifra nada: tu usuario y contraseña viajan en claro. Usa SFTP o FTPS si el servidor lo permite.",
                                  systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .formStyle(.grouped)
                Divider()
                HStack {
                    Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Guardar") { save() }
                    Button("Conectar") { save(); onConnect(draft) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(draft.host.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(12)
            }
        }
    }

    // MARK: Acciones

    private func select(_ id: Site.ID) {
        guard let site = store.sites.first(where: { $0.id == id }) else { return }
        selectedID = id
        draft = site
        password = Keychain.password(for: site) ?? ""
        passphrase = Keychain.passphrase(for: site) ?? ""
    }

    private func newSite() {
        let site = Site(name: "Nuevo sitio")
        store.upsert(site)
        select(site.id)
    }

    private func delete(_ site: Site) {
        store.remove(site)
        selectedID = nil
        if let first = store.sites.first { select(first.id) }
    }

    private func save() {
        draft.host = draft.host.trimmingCharacters(in: .whitespaces)
        store.upsert(draft)
        if draft.savePassword { Keychain.setPassword(password, for: draft) } else { Keychain.set("", account: "pw-\(draft.id.uuidString)") }
        Keychain.setPassphrase(passphrase, for: draft)
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = AccessManager.realHome.appendingPathComponent(".ssh")
        panel.message = "Elige tu clave privada (por ejemplo id_ed25519)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        draft.keyBookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        draft.keyDisplayName = url.lastPathComponent
    }

    private func importFileZilla() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.xml]
        panel.showsHiddenFiles = true
        panel.message = "Elige el archivo sitemanager.xml de FileZilla (en ~/.config/filezilla o Biblioteca)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try store.importFileZilla(from: url)
            importMessage = "Se importaron \(count) sitios."
            if let first = store.sites.last { select(first.id) }
        } catch {
            importMessage = "No se pudo importar: \(ZarpaFTPError.describe(error))"
        }
    }
}
