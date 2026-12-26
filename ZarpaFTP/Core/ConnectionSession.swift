import Foundation
import SwiftUI
import Network
import Combine
import UniformTypeIdentifiers

struct HostKeyPrompt: Identifiable {
    let id = UUID()
    let host: String
    let port: Int
    let keyType: String
    let fingerprint: String
    /// true si ya teníamos otra clave guardada para este servidor (posible suplantación)
    let changed: Bool
    let resolve: (Bool) -> Void
}

enum ConnectionState: Equatable {
    case disconnected
    case connecting
    case connected
    case failed(String)
}

@MainActor
final class ConnectionSession: ObservableObject {
    @Published private(set) var state: ConnectionState = .disconnected
    @Published private(set) var site: Site?
    @Published var hostKeyPrompt: HostKeyPrompt?
    @Published private(set) var securityNote: String?
    @Published var showSiteManager = false
    @Published var showWelcome = false
    @Published var showSync = false
    @Published var showSearch = false
    @Published var showTerminal = false
    @Published var previewModel: PreviewModel?
    @Published var permissionsRequest: PermissionsRequest?

    let local: BrowserModel
    let remote = BrowserModel(side: .remote, startPath: "/")
    let queue = TransferQueue()
    let editor = RemoteEditor()

    private var client: RemoteClient?
    private var factory: (() -> RemoteClient)?
    private let settings = AppSettings.shared
    private let access = AccessManager.shared
    private var bag = Set<AnyCancellable>()

    private static let lastLocalKey = "zarpaftp.lastLocalPath"
    private static func lastRemoteKey(_ site: Site) -> String { "zarpaftp.lastRemotePath.\(site.id.uuidString)" }

    init() {
        local = BrowserModel(side: .local, startPath: AccessManager.realHome.path)
        local.provider = LocalProvider()
        queue.onIdle = { [weak self] in
            self?.local.reload()
            self?.remote.reload()
        }
        // Se vuelve a la última carpeta local abierta. No se comprueba antes si existe (en el sandbox esa comprobación falla en
        // carpetas como Descargas); si no se puede abrir porque ya no existe, se vuelve a la carpeta personal.
        let home = AccessManager.realHome.path
        if let saved = UserDefaults.standard.string(forKey: Self.lastLocalKey), saved != home {
            local.fallbackPath = home
            local.navigate(to: saved)
        } else {
            local.navigate(to: home)
        }

        // Se recuerdan las carpetas abiertas para volver a ellas la próxima vez.
        local.$path.dropFirst().sink { path in
            UserDefaults.standard.set(path, forKey: Self.lastLocalKey)
        }.store(in: &bag)
        remote.$path.dropFirst().sink { [weak self] path in
            guard let self, self.state == .connected, let site = self.site, path != "/" else { return }
            UserDefaults.standard.set(path, forKey: Self.lastRemoteKey(site))
        }.store(in: &bag)
    }

    var isConnected: Bool { state == .connected }

    /// Cliente principal (conexión abierta), para operaciones puntuales como sincronizar.
    var currentClient: RemoteClient? { client }

    /// Crea una conexión nueva e independiente al servidor actual.
    var makeClient: (() -> RemoteClient)? { factory }

    // MARK: Conexión

    func connect(_ site: Site, password: String?, passphrase: String?) async {
        guard state != .connecting else { return }
        guard LicenseStore.shared.isAllowed else {
            LicenseStore.shared.showPurchase = true
            return
        }
        if client != nil { await disconnect() }
        state = .connecting
        securityNote = nil
        self.site = site

        // Clave privada (el fichero se lee mediante un marcador con ámbito de seguridad)
        var keyContents: String?
        if site.protocolType == .sftp, site.auth == .privateKey {
            do {
                keyContents = try readPrivateKey(site)
            } catch {
                state = .failed(ZarpaFTPError.describe(error))
                return
            }
        }

        let decide: HostKeyDecider = { [weak self] host, port, openSSH in
            await self?.decideHostKey(host: host, port: port, openSSHKey: openSSH) ?? false
        }

        let candidates = Self.candidates(for: site)
        var failures: [String] = []

        for candidate in candidates {
            let label = String(localized: "\(candidate.protocolType.shortName) (puerto \(candidate.port))")
            // Un puerto SSH cerrado se descarta en pocos segundos en vez de esperar al timeout largo
            if candidates.count > 1, candidate.protocolType == .sftp,
               !(await Self.portOpen(candidate.host, candidate.port)) {
                failures.append(String(localized: "\(label): puerto cerrado o sin respuesta"))
                continue
            }
            let make = Self.makeFactory(site: candidate, password: password ?? "", passphrase: passphrase ?? "",
                                        privateKey: keyContents, decide: decide)
            let primary = make()
            do {
                let start = try await primary.connect()
                client = primary
                factory = make
                self.site = candidate
                remote.provider = RemoteProvider(client: primary)
                queue.makeClient = make
                editor.makeClient = make
                queue.siteKey = candidate.bookmarkKey
                queue.loadResumable()
                if candidate.protocolType == .ftp {
                    var note = String(localized: "Conexión FTP sin cifrar: usuario y contraseña viajan en claro.")
                    if !failures.isEmpty { let earlier = failures.joined(separator: " · ")
                    note += " " + String(localized: "Antes falló: \(earlier)") }
                    securityNote = note
                }
                let savedRemote = UserDefaults.standard.string(forKey: Self.lastRemoteKey(candidate))
                state = .connected
                remote.reset()
                remote.navigate(to: start)
                SiteStore.shared.markUsed(candidate.id)
                // Vuelve a la carpeta donde se estaba, si sigue existiendo.
                if let savedRemote, savedRemote != start {
                    Task { [weak self] in
                        if (try? await primary.list(savedRemote)) != nil { self?.remote.navigate(to: savedRemote) }
                    }
                }
                return
            } catch {
                await primary.disconnect()
                if candidates.count == 1 {
                    state = .failed(ZarpaFTPError.describe(error))
                    return
                }
                if ZarpaFTPError.isHostKeyRejected(error) {
                    state = .failed(ZarpaFTPError.describe(error))
                    return
                }
                if ZarpaFTPError.isAuthError(error) {
                    // El servidor sí habla este protocolo: el problema son los datos de acceso
                    state = .failed(String(localized: "El servidor respondió por \(label), pero rechazó el usuario o la contraseña. Revísalos."))
                    return
                }
                failures.append("\(label): \(ZarpaFTPError.describe(error))")
            }
        }
        state = .failed(String(localized: "No se pudo conectar con ninguna combinación:") + "\n" + failures.joined(separator: "\n"))
    }

    /// Combinaciones a probar, de más a menos seguras.
    private static func candidates(for site: Site) -> [Site] {
        guard site.protocolType == .auto else { return [site] }
        let standard: Set<Int> = [0, 21, 22, 990]
        let custom = !standard.contains(site.port)
        let plan: [(SiteProtocol, Int)] = [(.sftp, 22), (.ftpsExplicit, 21), (.ftpsImplicit, 990), (.ftp, 21)]
        return plan.map { proto, port in
            var c = site
            c.protocolType = proto
            c.port = custom ? site.port : port
            c.auth = .password
            return c
        }
    }

    /// Comprueba por TCP si hay algo escuchando en el puerto.
    private static func portOpen(_ host: String, _ port: Int, timeout: TimeInterval = 4) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { cont.resume(returning: false); return }
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let once = OnceFlag()
            let finish: (Bool) -> Void = { result in
                if once.fire() {
                    connection.cancel()
                    cont.resume(returning: result)
                }
            }
            connection.stateUpdateHandler = { newState in
                switch newState {
                case .ready: finish(true)
                case .failed: finish(false)
                default: break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }

    func disconnect() async {
        await editor.finishAll()
        editor.makeClient = nil
        previewModel?.cleanUp()
        previewModel = nil
        queue.reset()
        remote.reset()
        remote.provider = nil
        let c = client
        client = nil
        factory = nil
        state = .disconnected
        securityNote = nil
        site = nil
        if let c { await c.disconnect() }
    }

    private static func makeFactory(site: Site, password: String, passphrase: String, privateKey: String?,
                                    decide: @escaping HostKeyDecider) -> () -> RemoteClient {
        return {
            switch site.protocolType {
            case .sftp:
                return SFTPRemoteClient(
                    host: site.host, port: site.port,
                    credentials: .init(username: site.username, password: password, privateKey: privateKey, passphrase: passphrase),
                    initialPath: site.initialRemotePath,
                    decideHostKey: decide)
            case .ftp, .ftpsExplicit, .ftpsImplicit, .auto:
                let security: FTPClient.Security
                switch site.protocolType {
                case .ftpsExplicit: security = .explicitTLS
                case .ftpsImplicit: security = .implicitTLS
                default: security = .none
                }
                return FTPClient(host: site.host, port: site.port, username: site.username, password: password,
                                 security: security, verifyCertificates: !site.acceptInvalidCertificates,
                                 initialPath: site.initialRemotePath)
            }
        }
    }

    private func readPrivateKey(_ site: Site) throws -> String {
        guard let bookmark = site.keyBookmark else {
            throw ZarpaFTPError.message(String(localized: "Este sitio usa clave privada pero no hay ninguna seleccionada."))
        }
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        guard url.startAccessingSecurityScopedResource() else {
            throw ZarpaFTPError.message(String(localized: "No hay permiso para leer la clave privada. Vuelve a seleccionarla en el sitio."))
        }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw ZarpaFTPError.message(String(localized: "No se pudo leer el archivo de clave privada."))
        }
        return text
    }

    // MARK: Clave del servidor (primera conexión / cambio)

    private func decideHostKey(host: String, port: Int, openSSHKey: String) async -> Bool {
        let store = KnownHostsStore.shared
        if let known = store.storedKey(host: host, port: port), known == openSSHKey { return true }
        let changed = store.storedKey(host: host, port: port) != nil
        // Si ya hay un aviso abierto (varias conexiones a la vez), espera.
        while hostKeyPrompt != nil { try? await Task.sleep(nanoseconds: 150_000_000) }
        if let known = store.storedKey(host: host, port: port), known == openSSHKey { return true }
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            hostKeyPrompt = HostKeyPrompt(
                host: host, port: port,
                keyType: KnownHostsStore.keyType(of: openSSHKey),
                fingerprint: KnownHostsStore.fingerprint(of: openSSHKey),
                changed: changed) { [weak self] accept in
                if accept { store.trust(host: host, port: port, openSSHKey: openSSHKey) }
                self?.hostKeyPrompt = nil
                cont.resume(returning: accept)
            }
        }
    }

    // MARK: Transferencias

    func upload(_ urls: [URL]) {
        guard let client, !urls.isEmpty else { return }
        let dir = remote.path
        Task { await queue.enqueueUploads(urls, toRemoteDir: dir, using: client) }
    }

    func downloadSelected() {
        download(remote.selectedItems())
    }

    func download(_ items: [FileItem]) {
        guard let client, !items.isEmpty else { return }
        let dir = URL(fileURLWithPath: local.path, isDirectory: true)
        Task { await queue.enqueueDownloads(items, toLocalDir: dir, using: client) }
    }

    func uploadSelected() {
        upload(local.selectedItems().map { URL(fileURLWithPath: $0.path) })
    }
}

// MARK: - Permisos, edición remota y vista previa

struct PermissionsRequest: Identifiable {
    let id = UUID()
    let items: [FileItem]
}

extension ConnectionSession {
    /// Cambia los permisos de los elementos; con `recursive` también a todo su contenido.
    func applyPermissions(_ items: [FileItem], mode: UInt32, recursive: Bool) {
        guard let client else { return }
        Task {
            var failure: String?
            func apply(_ path: String) async {
                do { try await client.setPermissions(path, mode: mode) }
                catch { if failure == nil { failure = ZarpaFTPError.describe(error) } }
            }
            func walk(_ dir: String) async {
                guard let children = try? await client.list(dir) else { return }
                for child in children {
                    if child.isSymlink { continue }
                    await apply(child.path)
                    if child.isDirectory { await walk(child.path) }
                }
            }
            for item in items {
                await apply(item.path)
                if recursive && item.isDirectory && !item.isSymlink { await walk(item.path) }
            }
            remote.reload()
            if let failure { remote.errorMessage = failure }
        }
    }

    /// Abre un archivo remoto en un editor y lo vuelve a subir cuando se guarda.
    func editRemote(_ item: FileItem, chooseApp: Bool, appURL given: URL? = nil) {
        guard isConnected, !item.isDirectory else { return }
        var appURL: URL? = given ?? (chooseApp ? nil : EditorApps.preferredAppURL())
        if chooseApp && given == nil {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.message = String(localized: "Elige la aplicación con la que editar el archivo")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            appURL = url
        }
        Task {
            do { try await editor.edit(item, appURL: appURL) }
            catch { remote.errorMessage = ZarpaFTPError.describe(error) }
        }
    }

    /// Vista previa con Quick Look de un archivo del Mac o del servidor.
    func preview(_ item: FileItem, isRemote: Bool) {
        guard !item.isDirectory else { return }
        previewModel?.cleanUp()
        if isRemote {
            guard isConnected else { return }
            previewModel = PreviewModel(remote: item, makeClient: factory)
        } else {
            previewModel = PreviewModel(localURL: URL(fileURLWithPath: item.path))
        }
    }

    func closePreview() {
        previewModel?.cleanUp()
        previewModel = nil
    }
}

final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func fire() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}
