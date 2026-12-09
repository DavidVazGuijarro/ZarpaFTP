import Foundation
import CryptoKit

// MARK: - Avisos por Telegram

enum TelegramAlerts {
    static var chatID: String {
        get { UserDefaults.standard.string(forKey: "telegramChatID") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "telegramChatID") }
    }
    static var token: String {
        get { Keychain.get(account: "telegram-token") ?? "" }
        set { Keychain.set(newValue, account: "telegram-token") }
    }
    static var enabled: Bool { FeatureFlags.integrationTools && !chatID.isEmpty && !token.isEmpty }

    /// Reenvía un aviso a Telegram (si está configurado). Nunca bloquea ni falla en voz alta.
    static func forward(title: String, body: String) {
        guard enabled else { return }
        let token = token, chat = chatID
        Task.detached { _ = await send(token: token, chat: chat, text: title + "\n" + body) }
    }

    /// Devuelve nil si salió bien, o el motivo del error.
    static func send(token: String, chat: String, text: String) async -> String? {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/sendMessage") else { return String(localized: "Token no válido.") }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "chat_id", value: chat), URLQueryItem(name: "text", value: text)]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if (resp as? HTTPURLResponse)?.statusCode == 200 { return nil }
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let d = obj["description"] as? String { return d }
            return "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)"
        } catch { return error.localizedDescription }
    }
}

// MARK: - Destinos en la nube

struct MirrorConfig: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case s3, webdav
        var id: String { rawValue }
        var title: String { self == .s3 ? String(localized: "S3 compatible (AWS, Backblaze B2, Cloudflare R2…)") : "WebDAV" }
    }
    var kind: Kind = .s3
    var endpoint = ""          // https://s3.eu-west-1.amazonaws.com  ·  https://nube.ejemplo.com/remote.php/dav/files/usuario
    var region = "auto"
    var bucket = ""
    var prefix = ""
    var accessKey = ""         // clave de acceso (S3) o usuario (WebDAV)
    var enabled = false
}

enum CloudMirror {
    private static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? s
    }
    private static func hmac(_ key: Data, _ msg: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(msg.utf8), using: SymmetricKey(data: key)))
    }
    private static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

    private static func s3Request(_ cfg: MirrorConfig, secret: String, key: String) -> URLRequest? {
        guard var base = URLComponents(string: cfg.endpoint), let host = base.host else { return nil }
        let path = "/" + ([cfg.bucket] + key.split(separator: "/").map(String.init)).map(enc).joined(separator: "/")
        base.percentEncodedPath = path
        guard let url = base.url else { return nil }
        let now = Date()
        let f1 = DateFormatter(); f1.locale = Locale(identifier: "en_US_POSIX"); f1.timeZone = TimeZone(identifier: "UTC"); f1.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let f2 = DateFormatter(); f2.locale = f1.locale; f2.timeZone = f1.timeZone; f2.dateFormat = "yyyyMMdd"
        let amz = f1.string(from: now), day = f2.string(from: now)
        let hostHeader = base.port.map { "\(host):\($0)" } ?? host
        let payload = "UNSIGNED-PAYLOAD"
        let canonical = "PUT\n\(path)\n\nhost:\(hostHeader)\nx-amz-content-sha256:\(payload)\nx-amz-date:\(amz)\n\nhost;x-amz-content-sha256;x-amz-date\n\(payload)"
        let scope = "\(day)/\(cfg.region)/s3/aws4_request"
        let toSign = "AWS4-HMAC-SHA256\n\(amz)\n\(scope)\n" + hex(Data(SHA256.hash(data: Data(canonical.utf8))))
        let kDate = hmac(Data(("AWS4" + secret).utf8), day)
        let kSigning = hmac(hmac(hmac(kDate, cfg.region), "s3"), "aws4_request")
        let signature = hex(hmac(kSigning, toSign))
        var req = URLRequest(url: url, timeoutInterval: 600)
        req.httpMethod = "PUT"
        req.setValue(amz, forHTTPHeaderField: "x-amz-date")
        req.setValue(payload, forHTTPHeaderField: "x-amz-content-sha256")
        req.setValue("AWS4-HMAC-SHA256 Credential=\(cfg.accessKey)/\(scope), SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=\(signature)", forHTTPHeaderField: "Authorization")
        return req
    }

    private static func davRequest(_ cfg: MirrorConfig, secret: String, path: String, method: String) -> URLRequest? {
        let base = cfg.endpoint.hasSuffix("/") ? String(cfg.endpoint.dropLast()) : cfg.endpoint
        let enc = path.split(separator: "/").map { enc(String($0)) }.joined(separator: "/")
        guard let url = URL(string: base + "/" + enc) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 600)
        req.httpMethod = method
        let cred = Data("\(cfg.accessKey):\(secret)".utf8).base64EncodedString()
        req.setValue("Basic \(cred)", forHTTPHeaderField: "Authorization")
        return req
    }

    /// Sube todos los archivos de `folder` a `<prefix>/<remoteFolder>/…`. Devuelve (subidos, error).
    static func upload(folder: URL, remoteFolder: String, cfg: MirrorConfig, secret: String) async -> (Int, String?) {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: []) else { return (0, String(localized: "No se pudo leer la copia.")) }
        let base = folder.path.count + 1
        var files: [(URL, String)] = []
        for case let url as URL in en where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            files.append((url, String(url.path.dropFirst(base))))
        }
        let prefix = cfg.prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let root = (prefix.isEmpty ? "" : prefix + "/") + remoteFolder
        var done = 0
        var madeDirs: Set<String> = []
        for (url, rel) in files {
            let key = root + "/" + rel
            do {
                var req: URLRequest?
                if cfg.kind == .s3 {
                    req = s3Request(cfg, secret: secret, key: key)
                } else {
                    var acc = ""
                    for part in key.split(separator: "/").dropLast() {
                        acc += (acc.isEmpty ? "" : "/") + part
                        if !madeDirs.contains(acc), let mk = davRequest(cfg, secret: secret, path: acc, method: "MKCOL") {
                            _ = try? await URLSession.shared.data(for: mk); madeDirs.insert(acc)
                        }
                    }
                    req = davRequest(cfg, secret: secret, path: key, method: "PUT")
                }
                guard let request = req else { return (done, String(localized: "La dirección del servicio no es válida.")) }
                let (data, resp) = try await URLSession.shared.upload(for: request, fromFile: url)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else {
                    let detail = String(data: data.prefix(200), encoding: .utf8) ?? ""
                    return (done, "\(rel): HTTP \(code) \(detail)")
                }
                done += 1
            } catch { return (done, "\(rel): \(error.localizedDescription)") }
        }
        return (done, nil)
    }
}

@MainActor
final class MirrorStore: ObservableObject {
    static let shared = MirrorStore()
    @Published var configs: [UUID: MirrorConfig] = [:] { didSet { save() } }
    @Published private(set) var status: [UUID: String] = [:]
    @Published private(set) var running: Set<UUID> = []
    private let url: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ZarpaFTP", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("mirror.json")
        if let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode([String: MirrorConfig].self, from: d) {
            configs = Dictionary(uniqueKeysWithValues: m.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
        }
    }

    private func save() {
        let m = Dictionary(uniqueKeysWithValues: configs.map { ($0.key.uuidString, $0.value) })
        if let d = try? JSONEncoder().encode(m) { try? d.write(to: url, options: .atomic) }
    }

    func config(_ id: UUID) -> MirrorConfig { configs[id] ?? MirrorConfig() }
    func secret(_ id: UUID) -> String { Keychain.get(account: "mirror-\(id.uuidString)") ?? "" }
    func setSecret(_ v: String, _ id: UUID) { Keychain.set(v, account: "mirror-\(id.uuidString)") }

    /// Copia en la nube la última instantánea de la copia.
    func mirror(job: BackupJob, snapshot: BackupSnapshot) {
        let cfg = config(job.id)
        guard FeatureFlags.integrationTools, cfg.enabled, !running.contains(job.id) else { return }
        running.insert(job.id); status[job.id] = String(localized: "Subiendo a la nube…")
        let secret = secret(job.id)
        let scope = ScopedFolder.open(job.destinationBookmark)
        let folder = snapshot.url
        let remote = job.folderName + "/" + snapshot.id
        Task {
            let (n, err) = await CloudMirror.upload(folder: folder, remoteFolder: remote, cfg: cfg, secret: secret)
            scope?.stopAccessingSecurityScopedResource()
            if let err {
                status[job.id] = String(localized: "Error al subir a la nube: \(err)")
                Notifier.post(title: String(localized: "La copia en la nube ha fallado"), body: "\(job.displayName): \(err)", id: "mirror-\(job.id)")
            } else {
                status[job.id] = String(localized: "Copia en la nube completada: \(n) archivos.")
            }
            running.remove(job.id)
        }
    }

    func test(_ id: UUID) {
        let cfg = config(id), secret = secret(id)
        guard !running.contains(id) else { return }
        running.insert(id); status[id] = String(localized: "Probando la conexión…")
        Task {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("zarpaftp-test-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            try? Data("ZarpaFTP".utf8).write(to: tmp.appendingPathComponent("prueba.txt"))
            let (_, err) = await CloudMirror.upload(folder: tmp, remoteFolder: "zarpaftp-prueba", cfg: cfg, secret: secret)
            try? FileManager.default.removeItem(at: tmp)
            status[id] = err.map { String(localized: "Error: \($0)") } ?? String(localized: "La conexión funciona.")
            running.remove(id)
        }
    }
}
