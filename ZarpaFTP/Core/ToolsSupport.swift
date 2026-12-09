import Foundation
import AppKit
import UserNotifications

// MARK: - Notificaciones locales

final class NotifierDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

enum Notifier {
    private static let delegate = NotifierDelegate()

    static func prepare() {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String, id: String = UUID().uuidString) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        TelegramAlerts.forward(title: title, body: body)
    }
}

// MARK: - Carpetas con permiso persistente

enum ScopedFolder {
    static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Resuelve el marcador y abre el acceso. Devuelve la URL y si hay que cerrar el acceso después.
    static func open(_ data: Data?) -> URL? {
        guard let data else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return nil }
        return url
    }

    @MainActor
    static func choose(message: String, startingAt: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Elegir")
        panel.message = message
        if let startingAt { panel.directoryURL = startingAt }
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Carpeta de iCloud Drive del usuario (el selector la mostrará si existe).
    static var iCloudDrive: URL {
        AccessManager.realHome.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }
}

// MARK: - Conexión sin interfaz (copias programadas)

enum HeadlessConnector {
    /// Conecta a un sitio guardado sin mostrar ventanas. Solo confía en claves de servidor SFTP ya conocidas.
    static func connect(_ site: Site) async throws -> RemoteClient {
        let password = Keychain.password(for: site) ?? ""
        let passphrase = Keychain.passphrase(for: site) ?? ""
        if site.auth == .password, site.username.lowercased() != "anonymous" {
            if !site.savePassword || password.isEmpty {
                throw ZarpaFTPError.message(String(localized: "Este sitio no tiene la contraseña guardada en el Llavero. Actívalo en el gestor de sitios para poder usarlo en tareas automáticas."))
            }
        }
        var keyContents: String?
        if site.protocolType == .sftp, site.auth == .privateKey {
            keyContents = try readKey(site)
        }
        let known: HostKeyDecider = { host, port, key in
            KnownHostsStore.shared.storedKey(host: host, port: port) == key
        }
        let plan: [Site]
        if site.protocolType == .auto {
            let standard: Set<Int> = [0, 21, 22, 990]
            let custom = !standard.contains(site.port)
            plan = [(SiteProtocol.sftp, 22), (.ftpsExplicit, 21), (.ftpsImplicit, 990), (.ftp, 21)].map { proto, port in
                var c = site; c.protocolType = proto; c.port = custom ? site.port : port; c.auth = .password; return c
            }
        } else {
            plan = [site]
        }
        var lastError: Error = ZarpaFTPError.notConnected
        for candidate in plan {
            let client = makeClient(candidate, password: password, passphrase: passphrase, key: keyContents, decide: known)
            do {
                _ = try await client.connect()
                return client
            } catch {
                await client.disconnect()
                if ZarpaFTPError.isHostKeyRejected(error) {
                    throw ZarpaFTPError.message(String(localized: "ZarpaFTP no conoce la clave de este servidor. Conéctate una vez desde la ventana principal y confía en ella."))
                }
                if ZarpaFTPError.isAuthError(error) { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    private static func makeClient(_ site: Site, password: String, passphrase: String, key: String?,
                                   decide: @escaping HostKeyDecider) -> RemoteClient {
        switch site.protocolType {
        case .sftp:
            return SFTPRemoteClient(host: site.host, port: site.port,
                                    credentials: .init(username: site.username, password: password, privateKey: key, passphrase: passphrase),
                                    initialPath: site.initialRemotePath, decideHostKey: decide)
        default:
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

    private static func readKey(_ site: Site) throws -> String {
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
}

// MARK: - Evitar App Nap mientras haya tareas programadas

enum BackgroundActivity {
    private static var token: NSObjectProtocol?
    static func begin() {
        guard token == nil else { return }
        token = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                      reason: "ZarpaFTP: copias programadas y monitor de webs")
    }
}
