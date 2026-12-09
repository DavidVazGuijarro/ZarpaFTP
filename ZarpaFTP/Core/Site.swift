import Foundation
import Security

// MARK: - Modelo de sitio

enum SiteProtocol: String, Codable, CaseIterable, Identifiable {
    case auto, sftp, ftp, ftpsExplicit, ftpsImplicit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Automático (recomendado)"
        case .sftp: return "SFTP (SSH)"
        case .ftp: return "FTP (sin cifrar)"
        case .ftpsExplicit: return "FTPS explícito (FTP sobre TLS)"
        case .ftpsImplicit: return "FTPS implícito"
        }
    }

    var defaultPort: Int {
        switch self {
        case .auto: return 0
        case .sftp: return 22
        case .ftp, .ftpsExplicit: return 21
        case .ftpsImplicit: return 990
        }
    }

    var isFTPFamily: Bool { self != .sftp }

    var shortName: String {
        switch self {
        case .auto: return "Auto"
        case .sftp: return "SFTP"
        case .ftp: return "FTP"
        case .ftpsExplicit, .ftpsImplicit: return "FTPS"
        }
    }
}

enum AuthMethod: String, Codable, CaseIterable, Identifiable {
    case password, privateKey
    var id: String { rawValue }
    var title: String { self == .password ? "Contraseña" : "Clave privada" }
}

struct Site: Identifiable, Codable, Hashable {
    var id = UUID()
    var name = ""
    var protocolType: SiteProtocol = .sftp
    var host = ""
    var port = 22
    var username = ""
    var auth: AuthMethod = .password
    var savePassword = true
    var keyBookmark: Data?
    var keyDisplayName: String?
    var initialRemotePath = ""
    var acceptInvalidCertificates = false

    var displayName: String { name.isEmpty ? (host.isEmpty ? "Sitio sin nombre" : host) : name }
}

// MARK: - Llavero

enum Keychain {
    private static let service = "es.davidvazguijarro.zarpaftp"

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecUseDataProtectionKeychain as String: true]
    }

    static func set(_ value: String, account: String) {
        delete(account: account)
        guard !value.isEmpty else { return }
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        SecItemAdd(q as CFDictionary, nil)
    }

    static func get(account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }

    static func password(for site: Site) -> String? { get(account: "pw-\(site.id.uuidString)") }
    static func setPassword(_ v: String, for site: Site) { set(v, account: "pw-\(site.id.uuidString)") }
    static func passphrase(for site: Site) -> String? { get(account: "kp-\(site.id.uuidString)") }
    static func setPassphrase(_ v: String, for site: Site) { set(v, account: "kp-\(site.id.uuidString)") }

    static func deleteAll(for site: Site) {
        delete(account: "pw-\(site.id.uuidString)")
        delete(account: "kp-\(site.id.uuidString)")
    }
}

// MARK: - Persistencia de sitios

@MainActor
final class SiteStore: ObservableObject {
    static let shared = SiteStore()

    @Published private(set) var sites: [Site] = []

    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ZarpaFTP", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("sites.json")
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Site].self, from: data) else { return }
        sites = decoded
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(sites) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func upsert(_ site: Site) {
        if let i = sites.firstIndex(where: { $0.id == site.id }) {
            sites[i] = site
        } else {
            sites.append(site)
        }
        save()
    }

    func remove(_ site: Site) {
        Keychain.deleteAll(for: site)
        sites.removeAll { $0.id == site.id }
        save()
    }

    func duplicate(_ site: Site) -> Site {
        var copy = site
        copy.id = UUID()
        copy.name = site.displayName + " (copia)"
        if let pw = Keychain.password(for: site) { Keychain.setPassword(pw, for: copy) }
        if let kp = Keychain.passphrase(for: site) { Keychain.setPassphrase(kp, for: copy) }
        upsert(copy)
        return copy
    }

    // MARK: Importar desde FileZilla (sitemanager.xml)

    @discardableResult
    func importFileZilla(from url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        let parser = FileZillaImporter(data: data)
        let imported = try parser.parse()
        for (site, password) in imported {
            upsert(site)
            if let password, !password.isEmpty { Keychain.setPassword(password, for: site) }
        }
        return imported.count
    }
}

/// Importador del gestor de sitios de FileZilla 3.x (sitemanager.xml).
final class FileZillaImporter: NSObject, XMLParserDelegate {
    private let data: Data
    private var results: [(Site, String?)] = []
    private var stack: [String] = []
    private var text = ""
    private var current: [String: String]?
    private var currentPassEncoding: String?
    private var parseError: Error?

    init(data: Data) { self.data = data }

    func parse() throws -> [(Site, String?)] {
        let p = XMLParser(data: data)
        p.delegate = self
        guard p.parse() else { throw parseError ?? p.parserError ?? ZarpaFTPError.message("El XML no es válido.") }
        return results
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        stack.append(elementName)
        text = ""
        if elementName == "Server" { current = [:] }
        if elementName == "Pass" { currentPassEncoding = attributeDict["encoding"] }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        defer { _ = stack.popLast() }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "Server":
            if let fields = current { appendSite(fields) }
            current = nil
        case "Host", "Port", "Protocol", "User", "Pass", "Name":
            if current != nil {
                current?[elementName] = value
                if elementName == "Pass" { current?["PassEnc"] = currentPassEncoding ?? "" }
            }
        default:
            break
        }
        text = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { self.parseError = parseError }

    private func appendSite(_ f: [String: String]) {
        guard let host = f["Host"], !host.isEmpty else { return }
        var site = Site()
        site.host = host
        site.name = f["Name"] ?? host
        site.username = f["User"] ?? ""
        switch Int(f["Protocol"] ?? "0") ?? 0 {
        case 1: site.protocolType = .sftp
        case 3: site.protocolType = .ftpsImplicit
        case 4: site.protocolType = .ftpsExplicit
        default: site.protocolType = .ftp
        }
        site.port = Int(f["Port"] ?? "") ?? site.protocolType.defaultPort
        site.initialRemotePath = ""
        var password: String? = nil
        if let raw = f["Pass"], !raw.isEmpty {
            if f["PassEnc"] == "base64", let d = Data(base64Encoded: raw) { password = String(data: d, encoding: .utf8) }
            else if f["PassEnc"] == "" { password = raw }
        }
        results.append((site, password))
    }
}
