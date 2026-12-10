import Foundation
import Citadel
import NIOCore
import NIOSSH
import Crypto

/// Decide si se confía en la clave de un servidor: (host, puerto, clave OpenSSH) -> ¿aceptar?
typealias HostKeyDecider = @Sendable (String, Int, String) async -> Bool

private final class HostKeyDelegate: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let host: String
    let port: Int
    let decide: HostKeyDecider

    init(host: String, port: Int, decide: @escaping HostKeyDecider) {
        self.host = host
        self.port = port
        self.decide = decide
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let openSSH = String(openSSHPublicKey: hostKey)
        let host = self.host, port = self.port, decide = self.decide
        Task {
            let accepted = await decide(host, port, openSSH)
            if accepted {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(ZarpaFTPError.hostKeyRejected)
            }
        }
    }
}

actor SFTPRemoteClient: RemoteClient {

    struct Credentials: Sendable {
        var username: String
        var password: String
        var privateKey: String?      // contenido del fichero de clave (OpenSSH)
        var passphrase: String
    }

    private let host: String
    private let port: Int
    private let credentials: Credentials
    private let initialPath: String
    private let decideHostKey: HostKeyDecider

    private var ssh: SSHClient?
    private var sftp: Citadel.SFTPClient?
    private var connectTask: Task<Void, Error>?

    // Ajustes de rendimiento: peticiones SFTP en vuelo a la vez
    private let readChunk: UInt32 = 64 * 1024
    private let readWindow = 16
    private let writeChunk = 32_000
    private let writeWindow = 24

    init(host: String, port: Int, credentials: Credentials, initialPath: String, decideHostKey: @escaping HostKeyDecider) {
        self.host = host
        self.port = port
        self.credentials = credentials
        self.initialPath = initialPath
        self.decideHostKey = decideHostKey
    }

    // MARK: Comandos remotos (copias de bases de datos)

    /// Ejecuta un comando por SSH y guarda su salida estándar en un archivo local.
    /// Devuelve los bytes escritos. Si el comando falla, el error incluye el texto de stderr.
    func runCommand(_ command: String, output: URL) async throws -> Int64 {
        try await ensureConnected()
        guard let ssh else { throw ZarpaFTPError.notConnected }
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        var written: Int64 = 0
        var errText = ""
        do {
            let stream = try await ssh.executeCommandStream(command)
            for try await chunk in stream {
                switch chunk {
                case .stdout(let buf):
                    let data = Data(buf.readableBytesView)
                    try handle.write(contentsOf: data)
                    written += Int64(data.count)
                case .stderr(let buf):
                    if errText.count < 4000 { errText += String(decoding: buf.readableBytesView, as: UTF8.self) }
                }
            }
        } catch {
            let detail = errText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !detail.isEmpty { throw ZarpaFTPError.message(detail) }
            throw error
        }
        return written
    }

    /// Ejecuta un comando y devuelve su salida (texto), para comandos cortos.
    func runCommandText(_ command: String) async throws -> String {
        try await ensureConnected()
        guard let ssh else { throw ZarpaFTPError.notConnected }
        var out = ""
        var errText = ""
        do {
            let stream = try await ssh.executeCommandStream(command)
            for try await chunk in stream {
                switch chunk {
                case .stdout(let buf): if out.count < 20_000 { out += String(decoding: buf.readableBytesView, as: UTF8.self) }
                case .stderr(let buf): if errText.count < 4000 { errText += String(decoding: buf.readableBytesView, as: UTF8.self) }
                }
            }
        } catch {
            let detail = errText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !detail.isEmpty { throw ZarpaFTPError.message(detail) }
            throw error
        }
        return out
    }

    // MARK: Conexión

    func connect() async throws -> String {
        try await ensureConnected()
        guard let sftp else { throw ZarpaFTPError.notConnected }
        if !initialPath.isEmpty { return initialPath }
        return try await sftp.getRealPath(atPath: ".")
    }

    func disconnect() async {
        connectTask?.cancel()
        connectTask = nil
        if let sftp { try? await sftp.close() }
        if let ssh { try? await ssh.close() }
        sftp = nil
        ssh = nil
    }

    private func ensureConnected() async throws {
        if let sftp, sftp.isActive, ssh?.isConnected == true { return }
        if let task = connectTask { return try await task.value }
        let task = Task { try await self.openConnection() }
        connectTask = task
        do {
            try await task.value
            connectTask = nil
        } catch {
            connectTask = nil
            throw error
        }
    }

    private func openConnection() async throws {
        if let sftp { try? await sftp.close() }
        if let ssh { try? await ssh.close() }
        sftp = nil
        ssh = nil

        let auth = try Self.authenticationMethod(credentials)
        let validator = SSHHostKeyValidator.custom(HostKeyDelegate(host: host, port: port, decide: decideHostKey))
        let client = try await SSHClient.connect(host: host,
                                                 port: port,
                                                 authenticationMethod: auth,
                                                 hostKeyValidator: validator,
                                                 reconnect: .never)
        let sftpClient = try await client.openSFTP()
        ssh = client
        sftp = sftpClient
    }

    private static func authenticationMethod(_ c: Credentials) throws -> SSHAuthenticationMethod {
        guard let key = c.privateKey, !key.isEmpty else {
            return .passwordBased(username: c.username, password: c.password)
        }
        let decryption: Data? = c.passphrase.isEmpty ? nil : Data(c.passphrase.utf8)
        let type: SSHKeyType
        do {
            type = try SSHKeyDetection.detectPrivateKeyType(from: key)
        } catch let detection as SSHKeyDetectionError where detection == .encryptedPrivateKey || detection == .passphraseRequired {
            throw ZarpaFTPError.message(String(localized: "La clave privada está cifrada. Indica su frase de paso en el sitio."))
        } catch {
            throw ZarpaFTPError.message(String(localized: "No se reconoce la clave privada. Usa una clave OpenSSH (ed25519 o RSA)."))
        }
        do {
            if type == .ed25519 {
                let k = try Curve25519.Signing.PrivateKey(sshEd25519: key, decryptionKey: decryption)
                return .ed25519(username: c.username, privateKey: k)
            } else if type == .rsa {
                let k = try Insecure.RSA.PrivateKey(sshRsa: key, decryptionKey: decryption)
                return .rsa(username: c.username, privateKey: k)
            }
        } catch let detection as SSHKeyDetectionError where detection == .incorrectPassphrase {
            throw ZarpaFTPError.message(String(localized: "La frase de paso de la clave es incorrecta."))
        }
        throw ZarpaFTPError.message(String(localized: "Tipo de clave no soportado todavía (\(type.description)). Usa ed25519 o RSA."))
    }

    private func client() async throws -> Citadel.SFTPClient {
        try await ensureConnected()
        guard let sftp else { throw ZarpaFTPError.notConnected }
        return sftp
    }

    // MARK: Operaciones de directorio

    func list(_ path: String) async throws -> [FileItem] {
        let sftp = try await client()
        let listing = try await sftp.listDirectory(atPath: path)
        var items: [FileItem] = []
        for name in listing {
            for entry in name.components {
                if entry.filename == "." || entry.filename == ".." { continue }
                let attrs = entry.attributes
                let mode = attrs.permissions ?? 0
                let kind = mode & 0o170000
                var isDir = kind == 0o040000
                let isLink = kind == 0o120000
                let full = RPath.join(path, entry.filename)
                if isLink {
                    // Un enlace simbólico a carpeta debe poder abrirse
                    if let target = try? await sftp.getAttributes(at: full), let tm = target.permissions {
                        isDir = tm & 0o170000 == 0o040000
                    }
                }
                items.append(FileItem(name: entry.filename,
                                      path: full,
                                      isDirectory: isDir,
                                      isSymlink: isLink,
                                      size: Int64(attrs.size ?? 0),
                                      modified: attrs.accessModificationTime?.modificationTime,
                                      permissions: attrs.permissions.map { Format.permissionString($0) }))
            }
        }
        return items
    }

    func makeDirectory(_ path: String) async throws {
        try await client().createDirectory(atPath: path)
    }

    func deleteFile(_ path: String) async throws {
        try await client().remove(at: path)
    }

    func deleteDirectory(_ path: String) async throws {
        try await client().rmdir(at: path)
    }

    func rename(_ from: String, to: String) async throws {
        try await client().rename(at: from, to: to)
    }

    func setPermissions(_ path: String, mode: UInt32) async throws {
        let sftp = try await client()
        var attrs = SFTPFileAttributes()
        attrs.permissions = mode & 0o7777
        try await sftp.setAttributes(at: path, to: attrs)
    }

    func fileSize(_ path: String) async throws -> Int64? {
        let sftp = try await client()
        do {
            let attrs = try await sftp.getAttributes(at: path)
            return Int64(attrs.size ?? 0)
        } catch let status as SFTPMessage.Status {
            return try Self.missingOrThrow(status)
        } catch SFTPError.errorStatus(let status) {
            return try Self.missingOrThrow(status)
        } catch {
            // Otras formas de decir «no existe» según el servidor (por ejemplo EOF en un archivo todavía nuevo).
            let text = String(describing: error).lowercased()
            if text.contains("eof") || text.contains("nosuchfile") { return nil }
            throw error
        }
    }

    /// Muchos hostings contestan «EOF» o «failure» en vez de «no existe» al consultar un archivo nuevo.
    /// Solo una conexión caída es un error de verdad.
    private static func missingOrThrow(_ status: SFTPMessage.Status) throws -> Int64? {
        switch status.errorCode {
        case .noConnection, .connectionLost: throw status
        default: return nil
        }
    }

    // MARK: Transferencias

    func download(remote: String, to local: URL, offset: Int64,
                  progress: @escaping ProgressHandler, isCancelled: @escaping CancelCheck) async throws {
        let sftp = try await client()
        let fm = FileManager.default
        if offset == 0 || !fm.fileExists(atPath: local.path) {
            guard fm.createFile(atPath: local.path, contents: nil) else {
                throw ZarpaFTPError.message(String(localized: "No se puede crear \(local.lastPathComponent). Comprueba los permisos de la carpeta."))
            }
        }
        let handle = try FileHandle(forWritingTo: local)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(offset))
        try handle.seek(toOffset: UInt64(offset))

        let chunk = readChunk
        let window = readWindow
        let throttle = Throttle(upload: false)
        let file = try await sftp.openFile(filePath: remote, flags: .read)
        var position = UInt64(offset)
        var finished = false
        do {
            while !finished {
                if isCancelled() { throw ZarpaFTPError.cancelled }
                // Lanzamos varias lecturas a la vez para no depender de la latencia
                let start = position
                let blocks: [Data] = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                    for i in 0..<window {
                        let off = start + UInt64(i) * UInt64(chunk)
                        group.addTask {
                            let data = try await Self.readFully(file, offset: off, length: chunk)
                            return (i, data)
                        }
                    }
                    var out = [Data](repeating: Data(), count: window)
                    for try await (i, data) in group { out[i] = data }
                    return out
                }
                for block in blocks {
                    if block.isEmpty { finished = true; break }
                    try handle.write(contentsOf: block)
                    position += UInt64(block.count)
                    if block.count < Int(chunk) { finished = true; break }
                }
                progress(Int64(position))
                try await throttle.pace(blocks.reduce(0) { $0 + $1.count })
            }
            try await file.close()
        } catch {
            try? await file.close()
            throw error
        }
    }

    /// Lee exactamente `length` bytes (o menos si se llega al final del fichero).
    private static func readFully(_ file: SFTPFile, offset: UInt64, length: UInt32) async throws -> Data {
        var data = Data()
        while data.count < Int(length) {
            let wanted = length - UInt32(data.count)
            let buffer = try await file.read(from: offset + UInt64(data.count), length: wanted)
            if buffer.readableBytes == 0 { break }
            data.append(contentsOf: buffer.readableBytesView)
        }
        return data
    }

    func upload(local: URL, to remote: String, offset: Int64,
                progress: @escaping ProgressHandler, isCancelled: @escaping CancelCheck) async throws {
        let sftp = try await client()
        let source = try FileHandle(forReadingFrom: local)
        defer { try? source.close() }
        try source.seek(toOffset: UInt64(offset))

        var flags: SFTPOpenFileFlags = [.write, .create]
        if offset == 0 { flags.insert(.truncate) }
        let file: SFTPFile
        do { file = try await sftp.openFile(filePath: remote, flags: flags) }
        catch { throw Self.readable(error, step: "abrir", path: remote) }

        let chunk = writeChunk
        let window = writeWindow
        let throttle = Throttle(upload: true)
        var position = UInt64(offset)
        do {
            while true {
                if isCancelled() { throw ZarpaFTPError.cancelled }
                guard let data = try source.read(upToCount: chunk * window), !data.isEmpty else { break }
                let start = position
                try await withThrowingTaskGroup(of: Void.self) { group in
                    var cursor = 0
                    while cursor < data.count {
                        let end = min(cursor + chunk, data.count)
                        let slice = data.subdata(in: cursor..<end)
                        let writeOffset = start + UInt64(cursor)
                        group.addTask {
                            try await file.write(ByteBuffer(bytes: slice), at: writeOffset)
                        }
                        cursor = end
                    }
                    try await group.waitForAll()
                }
                position += UInt64(data.count)
                progress(Int64(position))
                try await throttle.pace(data.count)
            }
            try await file.close()
        } catch {
            try? await file.close()
            throw Self.readable(error, step: "escribir", path: remote)
        }
    }

    /// Convierte la respuesta de estado de SFTP en un mensaje que diga qué ha pasado de verdad.
    static func readable(_ error: Error, step: String, path: String) -> Error {
        guard let status = error as? SFTPMessage.Status else { return error }
        let code: String
        switch status.errorCode {
        case .ok: code = "ok"
        case .eof: code = "eof"
        case .noSuchFile: code = "noSuchFile"
        case .permissionDenied: code = "permissionDenied"
        case .failure: code = "failure"
        case .badMessage: code = "badMessage"
        case .noConnection: code = "noConnection"
        case .connectionLost: code = "connectionLost"
        case .unsupportedOperation: code = "unsupportedOperation"
        case .unknown(let n): code = "unknown\(n)"
        }
        let name = (path as NSString).lastPathComponent
        let extra = status.message.isEmpty ? "" : " — \(status.message)"
        switch status.errorCode {
        case .permissionDenied:
            return ZarpaFTPError.message(String(localized: "Permiso denegado en el servidor.") + " [\(code)] \(name)\(extra)")
        case .noSuchFile:
            return ZarpaFTPError.message(String(localized: "El archivo o la carpeta no existe en el servidor.") + " [\(code)] \(name)\(extra)")
        default:
            return ZarpaFTPError.message("SFTP [\(code)] \(step) \(name)\(extra)")
        }
    }
}
