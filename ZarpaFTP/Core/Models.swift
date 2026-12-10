import Foundation

// MARK: - Archivo / carpeta (local o remoto)

struct FileItem: Identifiable, Hashable, Sendable {
    var name: String
    var path: String            // ruta absoluta (local: ruta POSIX; remota: ruta del servidor)
    var isDirectory: Bool
    var isSymlink: Bool = false
    var size: Int64 = 0
    var modified: Date? = nil
    var permissions: String? = nil

    var id: String { path }
    var isHidden: Bool { name.hasPrefix(".") }
    var fileExtension: String { (name as NSString).pathExtension.lowercased() }

    // Claves no opcionales para poder ordenar en Table
    var modifiedKey: Date { modified ?? .distantPast }
    var permissionsKey: String { permissions ?? "" }

    /// Permisos como número (0o755) a partir de "rwxr-xr-x", si el servidor los da.
    var permissionBits: UInt32? {
        guard let p = permissions, p.count >= 9 else { return nil }
        let chars = Array(p.suffix(9))
        var mode: UInt32 = 0
        for (i, c) in chars.enumerated() where c != "-" && c != " " {
            let bit: UInt32 = 1 << UInt32(8 - i)
            switch (i % 3, c) {
            case (0, "r"), (1, "w"), (2, "x"), (2, "s"), (2, "t"): mode |= bit
            default: break
            }
        }
        return mode
    }
}

// MARK: - Rutas remotas (siempre con "/")

enum RPath {
    static func join(_ base: String, _ name: String) -> String {
        if base == "/" || base.isEmpty { return "/" + name }
        return base.hasSuffix("/") ? base + name : base + "/" + name
    }

    static func parent(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        guard let idx = p.lastIndex(of: "/") else { return "/" }
        let parent = String(p[..<idx])
        return parent.isEmpty ? "/" : parent
    }

    static func lastComponent(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        if p == "/" { return "/" }
        return String(p[p.index(after: (p.lastIndex(of: "/") ?? p.startIndex))...])
    }

    /// Migas de pan: [("/", "/"), ("home", "/home"), ("david", "/home/david")]
    static func breadcrumbs(_ path: String) -> [(name: String, path: String)] {
        var result: [(String, String)] = [("/", "/")]
        var acc = ""
        for part in path.split(separator: "/") {
            acc += "/" + part
            result.append((String(part), acc))
        }
        return result
    }

    /// Normaliza una ruta (también lo que se escribe en la barra de ruta):
    /// recorta espacios, añade la barra inicial y quita barras repetidas y la final ("/a//b/" -> "/a/b").
    static func normalize(_ input: String) -> String {
        let parts = input.trimmingCharacters(in: .whitespaces).split(separator: "/", omittingEmptySubsequences: true)
        return "/" + parts.joined(separator: "/")
    }
}

// MARK: - Formato

enum Format {
    static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useAll]
        return f
    }()

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func bytes(_ n: Int64) -> String { byteFormatter.string(fromByteCount: n) }

    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "" }
        return byteFormatter.string(fromByteCount: Int64(bytesPerSecond)) + "/s"
    }

    static func permissionString(_ mode: UInt32) -> String {
        let bits: [(UInt32, Character)] = [
            (0o400, "r"), (0o200, "w"), (0o100, "x"),
            (0o040, "r"), (0o020, "w"), (0o010, "x"),
            (0o004, "r"), (0o002, "w"), (0o001, "x")
        ]
        return String(bits.map { mode & $0.0 != 0 ? $0.1 : "-" })
    }
}

// MARK: - Protocolo cliente remoto

typealias ProgressHandler = @Sendable (Int64) -> Void
typealias CancelCheck = @Sendable () -> Bool

protocol RemoteClient: AnyObject, Sendable {
    /// Conecta y devuelve el directorio inicial.
    func connect() async throws -> String
    func disconnect() async
    func list(_ path: String) async throws -> [FileItem]
    func makeDirectory(_ path: String) async throws
    func deleteFile(_ path: String) async throws
    func deleteDirectory(_ path: String) async throws
    func rename(_ from: String, to: String) async throws
    /// Cambia los permisos Unix (por ejemplo 0o755).
    func setPermissions(_ path: String, mode: UInt32) async throws
    /// Tamaño de un fichero remoto, o nil si no existe.
    func fileSize(_ path: String) async throws -> Int64?
    func download(remote: String, to local: URL, offset: Int64,
                  progress: @escaping ProgressHandler, isCancelled: @escaping CancelCheck) async throws
    func upload(local: URL, to remote: String, offset: Int64,
                progress: @escaping ProgressHandler, isCancelled: @escaping CancelCheck) async throws
}

// MARK: - Errores

enum ZarpaFTPError: LocalizedError {
    case notConnected
    case cancelled
    case authFailed
    case hostKeyRejected
    case message(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return String(localized: "No hay conexión con el servidor.")
        case .cancelled: return String(localized: "Cancelado.")
        case .authFailed: return String(localized: "Usuario o contraseña incorrectos (o clave rechazada).")
        case .hostKeyRejected: return String(localized: "Has rechazado la clave del servidor. No se ha conectado.")
        case .message(let m): return m
        }
    }

    /// true si el servidor respondió pero rechazó usuario/contraseña/clave.
    static func isAuthError(_ error: Error) -> Bool {
        if let e = error as? ZarpaFTPError, case .authFailed = e { return true }
        let text = String(describing: error)
        return text.contains("allAuthenticationOptionsFailed") || text.contains("AuthenticationFailed")
    }

    static func isHostKeyRejected(_ error: Error) -> Bool {
        if let e = error as? ZarpaFTPError, case .hostKeyRejected = e { return true }
        return false
    }

    /// Respuesta «EOF» de SFTP (código 1): el servidor cierra el archivo antes de tiempo. Suele ser pasajera.
    static func isTransientSFTP(_ error: Error) -> Bool {
        if let e = error as? ZarpaFTPError {
            if case .message(let m) = e { return m.hasPrefix("SFTP [eof]") }
            return false
        }
        return String(describing: error).lowercased().contains("eof")
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? ZarpaFTPError { return e.errorDescription ?? "Error" }
        if isTransientSFTP(error) {
            return String(localized: "El servidor cerró la transferencia antes de tiempo (EOF). Reinténtalo; si se repite, baja las transferencias en paralelo en Ajustes.")
        }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, !ns.localizedDescription.isEmpty { return ns.localizedDescription }
        let text = String(describing: error)
        if text.contains("ChannelError") || text.contains("NIOCore") {
            return String(localized: "El servidor ha cerrado la conexión. Comprueba que admite SFTP en este puerto (muchos hostings compartidos solo ofrecen FTP/FTPS por el puerto 21).")
        }
        // Mensajes tipicos de SFTP/NIO, algo mas legibles
        if text.contains("permissionDenied") { return String(localized: "Permiso denegado en el servidor.") }
        if text.contains("noSuchFile") { return String(localized: "El archivo o la carpeta no existe en el servidor.") }
        if text.contains("connectionClosed") || text.contains("ioOnClosedChannel") || text.contains("connectionLost") {
            return String(localized: "Se ha perdido la conexión con el servidor.")
        }
        if text.contains("AuthenticationFailed") || text.contains("allAuthenticationOptionsFailed") {
            return ZarpaFTPError.authFailed.errorDescription ?? "Autenticacion fallida."
        }
        let local = error.localizedDescription
        return local.isEmpty ? text : local
    }
}
