import SwiftUI

@MainActor
struct MainView: View {
    @EnvironmentObject private var sites: SiteStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var access: AccessManager
    @StateObject private var session = ConnectionSession()
    @ObservedObject private var license = LicenseStore.shared

    @Environment(\.openWindow) private var openWindow
    @State private var passwordRequest: PasswordRequest?

    var body: some View {
        VStack(spacing: 0) {
            QuickConnectBar(session: session, onOpenSites: { session.showSiteManager = true }, connectSite: connect)
            Divider()
            VSplitView {
                HSplitView {
                    FilePaneView(model: session.local, session: session, side: .local)
                        .frame(minWidth: 380)
                    FilePaneView(model: session.remote, session: session, side: .remote)
                        .frame(minWidth: 380)
                }
                .frame(minHeight: 300)
                TransferPanelView(queue: session.queue, editor: session.editor)
                    .frame(minHeight: 110, idealHeight: 150)
            }
            TrialBanner()
            StatusBarView(session: session)
        }
        // zarpaftp://local?path=/ruta  (lo usa Órbita para abrir una carpeta del Mac en el panel local)
        .onOpenURL { url in
            guard url.scheme == "zarpaftp", url.host == "local",
                  let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "path" })?.value,
                  path.hasPrefix("/") else { return }
            var isDir: ObjCBool = false
            let folder = FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
                ? URL(fileURLWithPath: path).deletingLastPathComponent().path : path
            session.local.navigate(to: folder)
            NSApp.activate(ignoringOtherApps: true)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    if sites.sites.isEmpty {
                        Text("Aún no tienes sitios guardados")
                    }
                    ForEach(sites.sites) { site in
                        Button(site.displayName) { connect(site) }
                    }
                    Divider()
                    Button("Gestor de sitios…") { session.showSiteManager = true }
                    Button("Importar sitios…") { SiteImport.run() }
                } label: {
                    Label("Sitios", systemImage: "server.rack")
                }
                .help("Conectar a un sitio guardado")

                Button {
                    Task { await session.disconnect() }
                } label: {
                    Label("Desconectar", systemImage: "eject")
                }
                .disabled(session.state == .disconnected)
                .help("Cerrar la conexión")

                Button {
                    session.showSync = true
                } label: {
                    Label("Sincronizar", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(!session.isConnected)
                .help("Sincronizar las carpetas abiertas")

                Button {
                    openWindow(id: "help")
                } label: {
                    Label("Ayuda", systemImage: "questionmark.circle")
                }
                .help("Abrir la ayuda")
            }
        }
        .sheet(isPresented: $session.showSiteManager) {
            SiteManagerView(onConnect: { site in
                session.showSiteManager = false
                connect(site)
            })
            .environmentObject(sites)
        }
        .sheet(isPresented: $license.showPurchase) {
            PurchaseView(canClose: true)
        }
        .sheet(item: $passwordRequest) { request in
            PasswordPromptView(request: request) { password, passphrase in
                passwordRequest = nil
                guard let password else { return }
                // La contraseña escrita se guarda en el Llavero para no volver a pedirla.
                if request.site.savePassword, !password.isEmpty { Keychain.setPassword(password, for: request.site) }
                Task { await session.connect(request.site, password: password, passphrase: passphrase) }
            }
        }
        .sheet(item: $session.hostKeyPrompt) { prompt in
            HostKeyPromptView(prompt: prompt)
        }
        .sheet(item: $session.permissionsRequest) { request in
            PermissionsSheet(request: request) { mode, recursive in
                session.applyPermissions(request.items, mode: mode, recursive: recursive)
            }
        }
        .sheet(item: $session.previewModel) { model in
            PreviewSheet(model: model) { session.closePreview() }
        }
        .sheet(isPresented: $session.showSync) {
            SyncView(session: session)
        }
        .sheet(isPresented: $session.showSearch) {
            SearchSheet(session: session)
        }
        .sheet(isPresented: $session.showTerminal) {
            TerminalSheet(session: session)
        }
        .sheet(isPresented: $session.showWelcome) {
            WelcomeView {
                settings.hasSeenWelcome = true
                session.showWelcome = false
            }
        }
        .focusedSceneObject(session)
        .onReceive(access.$grantedFolders) { _ in
            // Al conceder o quitar acceso, el panel local se recarga solo.
            DispatchQueue.main.async { session.local.reload() }
        }
        .tint(settings.theme.color)
        .preferredColorScheme(settings.appearance.colorScheme)
        .onAppear {
            settings.applyAppearance()
            RemoteEditor.cleanOldFiles()
            if !settings.hasSeenWelcome { session.showWelcome = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .showWelcomeRequested)) { _ in
            if !session.showWelcome { session.showWelcome = true }
        }
        .navigationTitle(session.site.map { "ZarpaFTP — \($0.displayName)" } ?? "ZarpaFTP")
    }

    /// Conecta a un sitio guardado, pidiendo la contraseña si no está en el Llavero.
    private func connect(_ site: Site) {
        let needsSecret = site.auth == .password
        let storedPassword = Keychain.password(for: site)
        let storedPassphrase = Keychain.passphrase(for: site)

        if needsSecret && (storedPassword == nil || !site.savePassword) && !(site.protocolType != .sftp && site.username.isEmpty) {
            passwordRequest = PasswordRequest(site: site, askPassphrase: false)
        } else {
            Task { await session.connect(site, password: storedPassword, passphrase: storedPassphrase) }
        }
    }
}

struct PasswordRequest: Identifiable {
    let id = UUID()
    let site: Site
    let askPassphrase: Bool
}

// MARK: - Barra de conexión rápida

@MainActor
struct QuickConnectBar: View {
    @ObservedObject var session: ConnectionSession
    @EnvironmentObject private var sites: SiteStore
    var onOpenSites: () -> Void
    var connectSite: (Site) -> Void

    @State private var proto: SiteProtocol = .auto
    @State private var host = ""
    @State private var user = ""
    @State private var password = ""
    @State private var port = ""

    /// Última conexión rápida: se recuerda al volver a abrir la app (la contraseña va en el Llavero).
    private enum Last {
        static let key = "zarpaftp.lastQuickConnect"
        static let account = "pw-last-quick-connect"

        static func save(proto: SiteProtocol, host: String, user: String, port: String, password: String) {
            UserDefaults.standard.set(["proto": proto.rawValue, "host": host, "user": user, "port": port], forKey: key)
            Keychain.set(password, account: account)
        }

        static func load() -> (proto: SiteProtocol, host: String, user: String, port: String, password: String)? {
            guard let d = UserDefaults.standard.dictionary(forKey: key) as? [String: String], let host = d["host"], !host.isEmpty else { return nil }
            return (SiteProtocol(rawValue: d["proto"] ?? "") ?? .auto, host, d["user"] ?? "", d["port"] ?? "", Keychain.get(account: account) ?? "")
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                let recent = Array(sites.sites.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }.prefix(10))
                if recent.isEmpty { Text("Aún no tienes sitios guardados") }
                ForEach(recent) { site in
                    Button(site.username.isEmpty ? site.host : "\(site.username)@\(site.host)") { connectSite(site) }
                }
            } label: {
                Label("Recientes", systemImage: "clock.arrow.circlepath")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Conexiones anteriores")

            Picker("Protocolo", selection: $proto) {
                ForEach(SiteProtocol.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 210)
            .onChange(of: proto) { port = "" }

            TextField("Servidor", text: $host).frame(minWidth: 160)
            TextField("Usuario", text: $user).frame(width: 120)
            SecureField("Contraseña", text: $password).frame(width: 130)
            TextField(proto == .auto ? String(localized: "Auto") : String(proto.defaultPort), text: $port).frame(width: 56)

            Button {
                quickConnect()
            } label: {
                Label(session.state == .connecting ? String(localized: "Conectando…") : String(localized: "Conectar"), systemImage: "bolt.horizontal")
            }
            .keyboardShortcut(.return, modifiers: [])
            .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || session.state == .connecting)

            Button {
                saveAsSite()
            } label: {
                Image(systemName: "plus.circle")
            }
            .help("Guardar como sitio")
            .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)

            Spacer(minLength: 0)
        }
        .textFieldStyle(.roundedBorder)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .onAppear {
            guard host.isEmpty, let last = Last.load() else { return }
            proto = last.proto
            host = last.host
            user = last.user
            password = last.password
            // El selector de protocolo borra el puerto al cambiar; se restaura después.
            DispatchQueue.main.async { port = last.port }
        }
    }

    private func makeSite() -> Site {
        var site = Site()
        site.protocolType = proto
        site.host = host.trimmingCharacters(in: .whitespaces)
        site.port = Int(port) ?? proto.defaultPort
        site.username = user
        site.name = host
        return site
    }

    private func quickConnect() {
        // Se guarda como sitio (sin duplicar) para que aparezca en Recientes y no pida la contraseña otra vez.
        let site = saveAsSite()
        Last.save(proto: proto, host: site.host, user: user, port: port, password: password)
        let secret = password.isEmpty ? Keychain.password(for: site) : password
        Task { await session.connect(site, password: secret, passphrase: nil) }
    }

    @discardableResult
    private func saveAsSite() -> Site {
        var site = makeSite()
        // Si ya hay un sitio igual se actualiza en vez de crear otro.
        if let same = SiteStore.shared.sites.first(where: { $0.host == site.host && $0.username == site.username && $0.protocolType == site.protocolType && $0.port == site.port }) {
            site.id = same.id
            site.name = same.name
        }
        SiteStore.shared.upsert(site)
        if !password.isEmpty { Keychain.setPassword(password, for: site) }
        return site
    }
}

// MARK: - Barra de estado

struct StatusBarView: View {
    @ObservedObject var session: ConnectionSession

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text).lineLimit(1)
            if let note = session.securityNote {
                Label(note, systemImage: "lock.open.trianglebadge.exclamationmark")
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .help(note)
            }
            Spacer()
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
    }

    private var icon: String {
        switch session.state {
        case .connected: return "checkmark.circle.fill"
        case .connecting: return "arrow.triangle.2.circlepath"
        case .failed: return "exclamationmark.triangle.fill"
        case .disconnected: return "circle"
        }
    }

    private var color: Color {
        switch session.state {
        case .connected: return .green
        case .failed: return .red
        default: return .secondary
        }
    }

    private var text: String {
        switch session.state {
        case .connected:
            let host = session.site?.host ?? ""
            let user = session.site?.username ?? ""
            let proto = session.site?.protocolType.shortName ?? ""
            let shownUser = user.isEmpty ? String(localized: "anónimo") : user
            return String(localized: "Conectado por \(proto) a \(host) como \(shownUser)")
        case .connecting: return String(localized: "Conectando…")
        case .failed(let message): return message
        case .disconnected: return String(localized: "Sin conexión")
        }
    }
}

// MARK: - Contraseña bajo demanda

struct PasswordPromptView: View {
    let request: PasswordRequest
    var onDone: (String?, String?) -> Void
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Contraseña para \(request.site.displayName)", systemImage: "key")
                .font(.headline)
            Text("\(request.site.username)@\(request.site.host)")
                .foregroundStyle(.secondary)
            SecureField("Contraseña", text: $password)
                .textFieldStyle(.roundedBorder)
                .onSubmit { onDone(password, nil) }
            HStack {
                Spacer()
                Button("Cancelar") { onDone(nil, nil) }.keyboardShortcut(.cancelAction)
                Button("Conectar") { onDone(password, nil) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

// MARK: - Aviso de clave de servidor

struct HostKeyPromptView: View {
    let prompt: HostKeyPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if prompt.changed {
                Label("La clave del servidor ha cambiado", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.red)
                Text("Es distinta de la que guardaste para \(prompt.host). Puede ser una reinstalación legítima del servidor, o alguien suplantándolo. No continúes si no esperabas este cambio.")
            } else {
                Label("Servidor desconocido", systemImage: "lock.shield")
                    .font(.headline)
                Text("Es la primera vez que te conectas a \(prompt.host):\(prompt.port). Comprueba que la huella coincide con la que te dio el administrador del servidor.")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(prompt.keyType).font(.caption).foregroundStyle(.secondary)
                Text(prompt.fingerprint)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            HStack {
                Spacer()
                Button("Cancelar") { prompt.resolve(false) }.keyboardShortcut(.cancelAction)
                Button(prompt.changed ? String(localized: "Confiar en la nueva clave") : String(localized: "Confiar y conectar")) { prompt.resolve(true) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .interactiveDismissDisabled()
    }
}
