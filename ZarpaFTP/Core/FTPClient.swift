import Foundation

// Cliente FTP / FTPS (explícito e implícito) sobre libcurl, que viene incluido en macOS.
// libcurl reutiliza la conexión de control entre operaciones del mismo "easy handle",
// y se reconecta solo si el servidor la cierra por inactividad.

private final class ProgressBox {
    let report: ProgressHandler
    let cancelled: CancelCheck
    let isUpload: Bool
    let base: Int64
    init(report: @escaping ProgressHandler, cancelled: @escaping CancelCheck, isUpload: Bool, base: Int64) {
        self.report = report
        self.cancelled = cancelled
        self.isUpload = isUpload
        self.base = base
    }
}

private final class DataBox {
    var data = Data()
}

private let ftpWriteCallback: curl_write_callback = { ptr, size, nmemb, userdata in
    guard let ptr, let userdata else { return 0 }
    let count = size * nmemb
    let box = Unmanaged<DataBox>.fromOpaque(userdata).takeUnretainedValue()
    box.data.append(UnsafeBufferPointer(start: UnsafeRawPointer(ptr).assumingMemoryBound(to: UInt8.self), count: count))
    return count
}

private let ftpProgressCallback: curl_xferinfo_callback = { userdata, dltotal, dlnow, ultotal, ulnow in
    guard let userdata else { return 0 }
    let box = Unmanaged<ProgressBox>.fromOpaque(userdata).takeUnretainedValue()
    box.report(box.base + Int64(box.isUpload ? ulnow : dlnow))
    return box.cancelled() ? 1 : 0
}

final class FTPClient: RemoteClient, @unchecked Sendable {

    enum Security { case none, explicitTLS, implicitTLS }

    private let host: String
    private let port: Int
    private let username: String
    private let password: String
    private let security: Security
    private let verifyCertificates: Bool
    private let initialPath: String

    private let queue = DispatchQueue(label: "es.davidvazguijarro.zarpaftp.ftp")
    private var handle: UnsafeMutableRawPointer?
    private let errorBuffer = UnsafeMutablePointer<CChar>.allocate(capacity: Int(CURL_ERROR_SIZE))
    private var mlsdSupported: Bool?

    init(host: String, port: Int, username: String, password: String,
         security: Security, verifyCertificates: Bool, initialPath: String) {
        self.host = host
        self.port = port
        self.username = username.isEmpty ? "anonymous" : username
        self.password = username.isEmpty && password.isEmpty ? "zarpaftp@localhost" : password
        self.security = security
        self.verifyCertificates = verifyCertificates
        self.initialPath = initialPath
        errorBuffer.initialize(repeating: 0, count: Int(CURL_ERROR_SIZE))
    }

    deinit {
        if let handle { curl_easy_cleanup(handle) }
        errorBuffer.deallocate()
    }

    // MARK: RemoteClient

    func connect() async throws -> String {
        try await onQueue {
            if self.handle == nil { self.handle = curl_easy_init() }
            guard self.handle != nil else { throw ZarpaFTPError.message(String(localized: "No se pudo inicializar libcurl.")) }
            // Hacer login y entrar en la raíz valida usuario/contraseña/TLS.
            let h = try self.prepare(url: self.rootURL)
            mu_opt_long(h, CURLOPT_NOBODY, 1)
            try self.perform(h)
            return self.initialPath.isEmpty ? "/" : self.initialPath
        }
    }

    func disconnect() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                if let h = self.handle { curl_easy_cleanup(h) }
                self.handle = nil
                cont.resume()
            }
        }
    }

    func list(_ path: String) async throws -> [FileItem] {
        try await onQueue {
            let url = self.url(for: path, directory: true)
            var attempts: [String?] = []
            if self.mlsdSupported != false { attempts.append("MLSD") }
            attempts.append("LIST -a")
            attempts.append(nil)

            var lastError: Error = ZarpaFTPError.message(String(localized: "No se pudo listar el directorio."))
            for command in attempts {
                do {
                    let text = try self.fetchListing(url: url, command: command)
                    if command == "MLSD" {
                        self.mlsdSupported = true
                        return FTPListParser.parseMLSD(text, parent: path)
                    }
                    if self.mlsdSupported == nil { self.mlsdSupported = false }
                    return FTPListParser.parseList(text, parent: path)
                } catch let error as ZarpaFTPError {
                    if case .cancelled = error { throw error }
                    if case .authFailed = error { throw error }
                    lastError = error
                } catch {
                    lastError = error
                }
            }
            throw lastError
        }
    }

    func makeDirectory(_ path: String) async throws { try await runCommands(["MKD " + path]) }
    func deleteFile(_ path: String) async throws { try await runCommands(["DELE " + path]) }
    func deleteDirectory(_ path: String) async throws { try await runCommands(["RMD " + path]) }
    func rename(_ from: String, to: String) async throws { try await runCommands(["RNFR " + from, "RNTO " + to]) }

    func setPermissions(_ path: String, mode: UInt32) async throws {
        let octal = String(mode & 0o7777, radix: 8)
        try await runCommands(["SITE CHMOD \(octal) \(path)"])
    }

    func fileSize(_ path: String) async throws -> Int64? {
        try await onQueue {
            let h = try self.prepare(url: self.url(for: path, directory: false))
            mu_opt_long(h, CURLOPT_NOBODY, 1)
            let code = curl_easy_perform(h)
            if code == CURLE_REMOTE_FILE_NOT_FOUND || code == CURLE_FTP_COULDNT_RETR_FILE { return nil }
            if code != CURLE_OK { throw self.error(for: code) }
            var size: curl_off_t = -1
            mu_info_off(h, CURLINFO_CONTENT_LENGTH_DOWNLOAD_T, &size)
            return size >= 0 ? Int64(size) : nil
        }
    }

    func download(remote: String, to local: URL, offset: Int64,
                  progress: @escaping ProgressHandler, isCancelled: @escaping CancelCheck) async throws {
        try await onQueue {
            let h = try self.prepare(url: self.url(for: remote, directory: false))
            guard let file = fopen(local.path, offset > 0 ? "ab" : "wb") else {
                throw ZarpaFTPError.message(String(localized: "No se puede escribir en \(local.path). Comprueba los permisos de la carpeta."))
            }
            defer { fclose(file) }

            mu_opt_ptr(h, CURLOPT_WRITEDATA, UnsafeMutableRawPointer(file))
            let limit = SpeedLimits.shared.perTransfer(upload: false)
            if limit > 0 { mu_opt_off(h, CURLOPT_MAX_RECV_SPEED_LARGE, curl_off_t(limit)) }
            if offset > 0 { mu_opt_off(h, CURLOPT_RESUME_FROM_LARGE, curl_off_t(offset)) }
            let box = ProgressBox(report: progress, cancelled: isCancelled, isUpload: false, base: offset)
            try withExtendedLifetime(box) {
                mu_set_progress(h, ftpProgressCallback, Unmanaged.passUnretained(box).toOpaque())
                try self.perform(h)
            }
        }
    }

    func upload(local: URL, to remote: String, offset: Int64,
                progress: @escaping ProgressHandler, isCancelled: @escaping CancelCheck) async throws {
        try await onQueue {
            let attrs = try FileManager.default.attributesOfItem(atPath: local.path)
            let total = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            guard let file = fopen(local.path, "rb") else {
                throw ZarpaFTPError.message(String(localized: "No se puede leer \(local.lastPathComponent)."))
            }
            defer { fclose(file) }

            let h = try self.prepare(url: self.url(for: remote, directory: false))
            mu_opt_long(h, CURLOPT_UPLOAD, 1)
            mu_opt_ptr(h, CURLOPT_READDATA, UnsafeMutableRawPointer(file))
            mu_opt_off(h, CURLOPT_INFILESIZE_LARGE, curl_off_t(total))
            let limit = SpeedLimits.shared.perTransfer(upload: true)
            if limit > 0 { mu_opt_off(h, CURLOPT_MAX_SEND_SPEED_LARGE, curl_off_t(limit)) }
            if offset > 0 { mu_opt_off(h, CURLOPT_RESUME_FROM_LARGE, curl_off_t(offset)) }
            let box = ProgressBox(report: progress, cancelled: isCancelled, isUpload: true, base: offset)
            try withExtendedLifetime(box) {
                mu_set_progress(h, ftpProgressCallback, Unmanaged.passUnretained(box).toOpaque())
                try self.perform(h)
            }
        }
    }

    // MARK: Internals

    private func onQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
            queue.async {
                do { cont.resume(returning: try work()) } catch { cont.resume(throwing: error) }
            }
        }
    }

    private var scheme: String { security == .implicitTLS ? "ftps" : "ftp" }

    private var rootURL: String { "\(scheme)://\(hostForURL):\(port)/%2F/" }

    private var hostForURL: String { host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host }

    /// Ruta absoluta del servidor -> URL FTP. "%2F" inicial = ruta absoluta (RFC 1738).
    private func url(for path: String, directory: Bool) -> String {
        var p = path.hasPrefix("/") ? String(path.dropFirst()) : path
        p = p.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? p
        var s = "\(scheme)://\(hostForURL):\(port)/%2F" + p
        if directory && !s.hasSuffix("/") { s += "/" }
        return s
    }

    private func prepare(url: String) throws -> UnsafeMutableRawPointer {
        guard let h = handle else { throw ZarpaFTPError.notConnected }
        curl_easy_reset(h)
        errorBuffer[0] = 0
        mu_opt_str(h, CURLOPT_URL, url)
        mu_opt_str(h, CURLOPT_USERNAME, username)
        mu_opt_str(h, CURLOPT_PASSWORD, password)
        mu_opt_ptr(h, CURLOPT_ERRORBUFFER, errorBuffer)
        mu_opt_long(h, CURLOPT_NOSIGNAL, 1)
        mu_opt_long(h, CURLOPT_CONNECTTIMEOUT, 20)
        mu_opt_long(h, CURLOPT_LOW_SPEED_LIMIT, 1)
        mu_opt_long(h, CURLOPT_LOW_SPEED_TIME, 60)
        mu_opt_long(h, CURLOPT_TCP_KEEPALIVE, 1)
        // Ignora la IP que anuncia el servidor en PASV (típico de servidores tras NAT/hosting)
        mu_opt_long(h, CURLOPT_FTP_SKIP_PASV_IP, 1)
        if security == .explicitTLS {
            mu_opt_long(h, CURLOPT_USE_SSL, 3) // CURLUSESSL_ALL (enum o macro según la versión de libcurl)
        }
        if security != .none {
            mu_opt_long(h, CURLOPT_SSL_VERIFYPEER, verifyCertificates ? 1 : 0)
            mu_opt_long(h, CURLOPT_SSL_VERIFYHOST, verifyCertificates ? 2 : 0)
        }
        return h
    }

    private func perform(_ h: UnsafeMutableRawPointer) throws {
        let code = curl_easy_perform(h)
        if code != CURLE_OK { throw error(for: code) }
    }

    private func error(for code: CURLcode) -> ZarpaFTPError {
        if code == CURLE_ABORTED_BY_CALLBACK { return .cancelled }
        if code == CURLE_LOGIN_DENIED { return .authFailed }
        var detail = String(cString: errorBuffer)
        if detail.isEmpty { detail = String(cString: curl_easy_strerror(code)) }
        if code == CURLE_PEER_FAILED_VERIFICATION || code == CURLE_SSL_CACERT_BADFILE || code == CURLE_SSL_CONNECT_ERROR {
            detail += " " + String(localized: "(si confías en este servidor, activa «Aceptar certificados no válidos» en el sitio)")
        }
        return .message(detail)
    }

    private func fetchListing(url: String, command: String?) throws -> String {
        let h = try prepare(url: url)
        if let command { mu_opt_str(h, CURLOPT_CUSTOMREQUEST, command) }
        let box = DataBox()
        try withExtendedLifetime(box) {
            mu_set_write(h, ftpWriteCallback, Unmanaged.passUnretained(box).toOpaque())
            try perform(h)
        }
        return String(data: box.data, encoding: .utf8) ?? String(data: box.data, encoding: .isoLatin1) ?? ""
    }

    private func runCommands(_ commands: [String]) async throws {
        // Evita inyección de comandos FTP a través de nombres con saltos de línea
        for c in commands where c.contains("\r") || c.contains("\n") {
            throw ZarpaFTPError.message(String(localized: "El nombre contiene caracteres no válidos."))
        }
        try await onQueue {
            let h = try self.prepare(url: self.rootURL)
            mu_opt_long(h, CURLOPT_NOBODY, 1)
            var list: UnsafeMutablePointer<curl_slist>? = nil
            for c in commands { list = curl_slist_append(list, c) }
            defer { curl_slist_free_all(list) }
            mu_opt_slist(h, CURLOPT_QUOTE, list)
            try self.perform(h)
        }
    }
}
