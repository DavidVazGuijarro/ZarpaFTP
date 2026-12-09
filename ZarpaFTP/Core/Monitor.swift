import Foundation
import Security
import Network

// MARK: - Modelos

struct MonitoredSite: Identifiable, Codable, Hashable {
    var id = UUID()
    var name = ""
    var url = "https://"
    var intervalMinutes = 5
    var keyword = ""
    var checkSSL = true
    var checkDomain = true
    var domainOverride = ""
    var notify = true
    var paused = false
    var ports = ""               // puertos TCP a comprobar, separados por comas (1.5)
    var checkEmailDNS = false    // MX, SPF y DMARC del dominio (1.5)

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? "https://"
        intervalMinutes = try c.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? 5
        keyword = try c.decodeIfPresent(String.self, forKey: .keyword) ?? ""
        checkSSL = try c.decodeIfPresent(Bool.self, forKey: .checkSSL) ?? true
        checkDomain = try c.decodeIfPresent(Bool.self, forKey: .checkDomain) ?? true
        domainOverride = try c.decodeIfPresent(String.self, forKey: .domainOverride) ?? ""
        notify = try c.decodeIfPresent(Bool.self, forKey: .notify) ?? true
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        ports = try c.decodeIfPresent(String.self, forKey: .ports) ?? ""
        checkEmailDNS = try c.decodeIfPresent(Bool.self, forKey: .checkEmailDNS) ?? false
    }

    var portList: [Int] {
        ports.split(whereSeparator: { ", ;".contains($0) }).compactMap { Int($0) }.filter { (1...65535).contains($0) }
    }

    var displayName: String { name.isEmpty ? (host ?? url) : name }
    var host: String? { URL(string: url.trimmingCharacters(in: .whitespaces))?.host }
    var isHTTPS: Bool { url.lowercased().hasPrefix("https://") }

    /// Dominio registrable (aproximado) para consultar su caducidad.
    var registrableDomain: String? {
        let o = domainOverride.trimmingCharacters(in: .whitespaces).lowercased()
        if !o.isEmpty { return o }
        guard let h = host?.lowercased() else { return nil }
        let parts = h.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return nil }
        let second: Set<String> = ["co.uk", "org.uk", "com.es", "org.es", "nom.es", "com.br", "com.au", "co.jp", "com.mx", "com.ar", "co.nz", "com.tr"]
        let last2 = parts.suffix(2).joined(separator: ".")
        if second.contains(last2), parts.count >= 3 { return parts.suffix(3).joined(separator: ".") }
        return last2
    }
}

enum SiteState: String, Codable { case unknown, up, down }

struct CheckSample: Codable, Hashable {
    var date: Date
    var ok: Bool
    var ms: Int
}

struct MonitorStatus: Codable {
    var state: SiteState = .unknown
    var since: Date = Date()
    var lastChecked: Date?
    var httpCode: Int?
    var responseMs: Int?
    var error: String?
    var sslExpiry: Date?
    var sslIssuer: String?
    var domainExpiry: Date?
    var domainCheckedAt: Date?
    var domainNote: String?
    var samples: [CheckSample] = []
    var alertedSSL: Int?
    var alertedDomain: Int?

    var uptime: Double? {
        guard !samples.isEmpty else { return nil }
        return Double(samples.filter { $0.ok }.count) / Double(samples.count)
    }
}

// MARK: - Comprobación

final class TrustCapture: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _expiry: Date?
    private var _issuer: String?
    var expiry: Date? { lock.lock(); defer { lock.unlock() }; return _expiry }
    var issuer: String? { lock.lock(); defer { lock.unlock() }; return _issuer }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust,
           let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first {
            let info = Self.info(of: leaf)
            lock.lock(); _expiry = info.0; _issuer = info.1; lock.unlock()
        }
        completionHandler(.performDefaultHandling, nil)
    }

    static func info(of cert: SecCertificate) -> (Date?, String?) {
        var expiry: Date?
        if let values = SecCertificateCopyValues(cert, [kSecOIDX509V1ValidityNotAfter] as CFArray, nil) as? [CFString: Any],
           let entry = values[kSecOIDX509V1ValidityNotAfter] as? [CFString: Any],
           let raw = entry[kSecPropertyKeyValue] {
            if let n = raw as? NSNumber { expiry = Date(timeIntervalSinceReferenceDate: n.doubleValue) }
            else if let d = raw as? Date { expiry = d }
        }
        let issuer: String? = SecCertificateCopySubjectSummary(cert) as String?
        return (expiry, issuer)
    }
}

struct CheckResult {
    var ok: Bool
    var code: Int?
    var ms: Int
    var error: String?
    var sslExpiry: Date?
}

enum SiteChecker {
    static func check(_ site: MonitoredSite) async -> CheckResult {
        guard let url = URL(string: site.url.trimmingCharacters(in: .whitespaces)), url.host != nil else {
            return CheckResult(ok: false, code: nil, ms: 0, error: String(localized: "La dirección no es válida."), sslExpiry: nil)
        }
        var first = await once(url, site)
        if !first.ok {
            // Reintento rápido para no dar falsas alarmas por un fallo puntual
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            first = await once(url, site)
        }
        return first
    }

    private static func once(_ url: URL, _ site: MonitoredSite) async -> CheckResult {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("ZarpaFTP-Monitor/1.0", forHTTPHeaderField: "User-Agent")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let capture = TrustCapture()
        let start = Date()
        do {
            let (data, response) = try await session.data(for: request, delegate: capture)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            var ok = code > 0 && (code < 400 || [401, 403, 405, 429].contains(code))
            var error: String?
            if !ok { error = "HTTP \(code)" }
            let kw = site.keyword.trimmingCharacters(in: .whitespaces)
            if ok, !kw.isEmpty {
                let body = String(decoding: data.prefix(2_000_000), as: UTF8.self)
                if !body.localizedCaseInsensitiveContains(kw) {
                    ok = false
                    error = String(localized: "No aparece el texto «\(kw)» en la página.")
                }
            }
            return CheckResult(ok: ok, code: code, ms: ms, error: error, sslExpiry: capture.expiry)
        } catch {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return CheckResult(ok: false, code: nil, ms: ms, error: describe(error), sslExpiry: capture.expiry)
        }
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return error.localizedDescription }
        switch ns.code {
        case NSURLErrorTimedOut: return String(localized: "Tiempo de espera agotado.")
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return String(localized: "No se encuentra el servidor (DNS).")
        case NSURLErrorCannotConnectToHost: return String(localized: "No se puede conectar con el servidor.")
        case NSURLErrorNotConnectedToInternet: return String(localized: "Este Mac no tiene conexión a Internet.")
        case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorSecureConnectionFailed:
            return String(localized: "Problema con el certificado SSL.")
        default: return ns.localizedDescription
        }
    }

    /// Caducidad del dominio mediante RDAP. Devuelve (fecha, nota si no está disponible).
    static func domainExpiry(_ domain: String) async -> (Date?, String?) {
        guard let url = URL(string: "https://rdap.org/domain/\(domain)") else { return (nil, nil) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/rdap+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let events = json["events"] as? [[String: Any]] else {
                return (nil, String(localized: "No disponible para este dominio."))
            }
            for e in events where (e["eventAction"] as? String) == "expiration" {
                if let s = e["eventDate"] as? String, let d = parseDate(s) { return (d, nil) }
            }
            return (nil, String(localized: "No disponible para este dominio."))
        } catch {
            return (nil, String(localized: "No se pudo consultar el registro del dominio."))
        }
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

// MARK: - Gestor

@MainActor
final class MonitorManager: ObservableObject {
    static let shared = MonitorManager()

    @Published var sites: [MonitoredSite] = [] { didSet { save() } }
    @Published private(set) var status: [UUID: MonitorStatus] = [:]
    @Published private(set) var checking: Set<UUID> = []
    @Published private(set) var extras: [UUID: [String]] = [:]

    private var loop: Task<Void, Never>?
    private let sitesURL: URL
    private let statusURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ZarpaFTP", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        sitesURL = dir.appendingPathComponent("monitor-sites.json")
        statusURL = dir.appendingPathComponent("monitor-status.json")
        if let data = try? Data(contentsOf: sitesURL) { sites = (try? JSONDecoder().decode([MonitoredSite].self, from: data)) ?? [] }
        if let data = try? Data(contentsOf: statusURL) {
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            status = (try? dec.decode([UUID: MonitorStatus].self, from: data)) ?? [:]
        }
    }

    private func save() {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(sites) { try? d.write(to: sitesURL, options: .atomic) }
        if let d = try? enc.encode(status) { try? d.write(to: statusURL, options: .atomic) }
    }

    // MARK: Datos para la interfaz

    func state(of id: UUID) -> MonitorStatus { status[id] ?? MonitorStatus() }

    var downCount: Int { sites.filter { !$0.paused && state(of: $0.id).state == .down }.count }
    var warningCount: Int {
        sites.filter { s in
            let st = state(of: s.id)
            return Self.daysLeft(st.sslExpiry).map { $0 <= 14 } == true || Self.daysLeft(st.domainExpiry).map { $0 <= 30 } == true
        }.count
    }

    static func daysLeft(_ date: Date?) -> Int? {
        guard let date else { return nil }
        return Int((date.timeIntervalSinceNow / 86_400).rounded(.down))
    }

    var overall: SiteState {
        if sites.isEmpty { return .unknown }
        if downCount > 0 { return .down }
        return sites.contains { state(of: $0.id).state == .up } ? .up : .unknown
    }

    // MARK: Edición

    func upsert(_ s: MonitoredSite) {
        if let i = sites.firstIndex(where: { $0.id == s.id }) { sites[i] = s } else { sites.append(s) }
        save()
        if s.notify { Notifier.prepare() }
        if s.host != nil { Task { await check(s) } }
    }

    /// Añade una web sin comprobarla todavía (la dirección aún no está rellena).
    func add(_ s: MonitoredSite) { sites.append(s) }

    func remove(_ s: MonitoredSite) {
        sites.removeAll { $0.id == s.id }
        status[s.id] = nil
        save()
    }

    // MARK: Ciclo de comprobación

    func start() {
        guard loop == nil else { return }
        BackgroundActivity.begin()
        if sites.contains(where: { $0.notify }) { Notifier.prepare() }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.checkDue()
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    private func checkDue() {
        let now = Date()
        for s in sites where !s.paused && s.host != nil && !checking.contains(s.id) {
            let last = status[s.id]?.lastChecked
            if let last, now.timeIntervalSince(last) < Double(max(1, s.intervalMinutes)) * 60 { continue }
            Task { await check(s) }
        }
    }

    func checkAll() { for s in sites { Task { await check(s) } } }

    func check(_ site: MonitoredSite) async {
        guard site.host != nil, !checking.contains(site.id) else { return }
        checking.insert(site.id)
        defer { checking.remove(site.id) }

        let result = await SiteChecker.check(site)
        var st = status[site.id] ?? MonitorStatus()
        let previous = st.state
        let newState: SiteState = result.ok ? .up : .down

        st.lastChecked = Date()
        st.httpCode = result.code
        st.responseMs = result.ms
        st.error = result.ok ? nil : result.error
        st.samples.append(CheckSample(date: Date(), ok: result.ok, ms: result.ms))
        if st.samples.count > 2500 { st.samples.removeFirst(st.samples.count - 2500) }
        if newState != previous { st.since = Date() }
        st.state = newState

        // SSL
        if site.checkSSL, site.isHTTPS {
            if let exp = result.sslExpiry {
                if st.sslExpiry != nil, let old = st.sslExpiry, exp.timeIntervalSince(old) > 86_400 * 2 { st.alertedSSL = nil }
                st.sslExpiry = exp
            }
        } else { st.sslExpiry = nil }

        // Dominio (como mucho cada 12 horas)
        if site.checkDomain, let domain = site.registrableDomain {
            if st.domainCheckedAt == nil || Date().timeIntervalSince(st.domainCheckedAt!) > 12 * 3600 {
                let (date, note) = await SiteChecker.domainExpiry(domain)
                st.domainCheckedAt = Date()
                if let date {
                    if let old = st.domainExpiry, date.timeIntervalSince(old) > 86_400 * 2 { st.alertedDomain = nil }
                    st.domainExpiry = date
                    st.domainNote = nil
                } else {
                    st.domainNote = note
                }
            }
        } else { st.domainExpiry = nil; st.domainNote = nil }

        // Avisos
        if site.notify {
            if previous != .down, newState == .down {
                Notifier.post(title: String(localized: "\(site.displayName) no responde"),
                              body: result.error ?? String(localized: "El sitio parece estar caído."), id: "down-\(site.id)")
            } else if previous == .down, newState == .up {
                Notifier.post(title: String(localized: "\(site.displayName) vuelve a funcionar"),
                              body: String(localized: "Responde de nuevo en \(result.ms) ms."), id: "up-\(site.id)")
            }
            if let days = Self.daysLeft(st.sslExpiry), let level = [0, 1, 3, 7, 14].first(where: { days <= $0 }) {
                if st.alertedSSL == nil || level < st.alertedSSL! {
                    st.alertedSSL = level
                    let body = days < 0 ? String(localized: "El certificado SSL ha caducado.") : String(localized: "El certificado SSL caduca en \(days) días.")
                    Notifier.post(title: site.displayName, body: body, id: "ssl-\(site.id)")
                }
            }
            if let days = Self.daysLeft(st.domainExpiry), let level = [0, 7, 14, 30, 60].first(where: { days <= $0 }) {
                if st.alertedDomain == nil || level < st.alertedDomain! {
                    st.alertedDomain = level
                    let body = days < 0 ? String(localized: "El dominio ha caducado.") : String(localized: "El dominio caduca en \(days) días.")
                    Notifier.post(title: site.displayName, body: body, id: "domain-\(site.id)")
                }
            }
        }

        // Comprobaciones extra (1.5)
        if FeatureFlags.integrationTools {
            var issues: [String] = []
            if let host = site.host {
                for port in site.portList {
                    if !(await ExtraChecks.portOpen(host: host, port: port)) {
                        issues.append(String(localized: "El puerto \(port) no responde."))
                    }
                }
            }
            if site.checkEmailDNS, let domain = site.registrableDomain {
                issues += await ExtraChecks.emailDNSIssues(domain)
            }
            let previousIssues = extras[site.id] ?? []
            extras[site.id] = issues
            if site.notify {
                for issue in issues where !previousIssues.contains(issue) {
                    Notifier.post(title: site.displayName, body: issue, id: "extra-\(site.id)-\(issue.hashValue)")
                }
            }
        }

        status[site.id] = st
        save()
    }
}

// MARK: - Comprobaciones extra

enum ExtraChecks {
    static func portOpen(host: String, port: Int) async -> Bool {
        guard let p = NWEndpoint.Port(rawValue: UInt16(port)) else { return false }
        return await withCheckedContinuation { cont in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: p, using: .tcp)
            let box = OnceBox()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: if box.fire() { conn.cancel(); cont.resume(returning: true) }
                case .failed, .cancelled: if box.fire() { cont.resume(returning: false) }
                default: break
                }
            }
            conn.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
                if box.fire() { conn.cancel(); cont.resume(returning: false) }
            }
        }
    }

    private final class OnceBox: @unchecked Sendable {
        private let lock = NSLock(); private var done = false
        func fire() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }

    /// Consulta DNS por HTTPS (Cloudflare). Devuelve los textos de los registros, o nil si no se pudo consultar.
    static func dns(_ name: String, type: String) async -> [String]? {
        var c = URLComponents(string: "https://cloudflare-dns.com/dns-query")!
        c.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "type", value: type)]
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let answers = obj["Answer"] as? [[String: Any]] ?? []
        return answers.compactMap { ($0["data"] as? String)?.replacingOccurrences(of: "\"", with: "") }
    }

    static func emailDNSIssues(_ domain: String) async -> [String] {
        var out: [String] = []
        guard let mx = await dns(domain, type: "MX") else { return [] }       // sin red: no avisamos
        if mx.isEmpty { out.append(String(localized: "El dominio no tiene registros MX (correo).")) }
        if let txt = await dns(domain, type: "TXT"), !txt.contains(where: { $0.lowercased().hasPrefix("v=spf1") }) {
            out.append(String(localized: "Falta el registro SPF del dominio."))
        }
        if let dmarc = await dns("_dmarc." + domain, type: "TXT"), !dmarc.contains(where: { $0.lowercased().hasPrefix("v=dmarc1") }) {
            out.append(String(localized: "Falta el registro DMARC del dominio."))
        }
        return out
    }
}
