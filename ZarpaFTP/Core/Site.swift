import Foundation
import Security

// MARK: - Modelo de sitio

enum SiteProtocol: String, Codable, CaseIterable, Identifiable {
    case auto, sftp, ftp, ftpsExplicit, ftpsImplicit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return String(localized: "Automático (recomendado)")
        case .sftp: return "SFTP (SSH)"
        case .ftp: return String(localized: "FTP (sin cifrar)")
        case .ftpsExplicit: return String(localized: "FTPS explícito (FTP sobre TLS)")
        case .ftpsImplicit: return String(localized: "FTPS implícito")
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
        case .auto: return String(localized: "Auto")
        case .sftp: return "SFTP"
        case .ftp: return "FTP"
        case .ftpsExplicit, .ftpsImplicit: return "FTPS"
        }
    }
}

enum AuthMethod: String, Codable, CaseIterable, Identifiable {
    case password, privateKey
    var id: String { rawValue }
    var title: String { self == .password ? String(localized: "Contraseña") : String(localized: "Clave privada") }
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
    /// Última vez que se conectó (para la lista de recientes).
    var lastUsed: Date?

    var displayName: String { name.isEmpty ? (host.isEmpty ? String(localized: "Sitio sin nombre") : host) : name }
}

// MARK: - Llavero

enum Keychain {
    private static let service = "es.davidvazguijarro.zarpaftp"

    /// Llavero moderno (necesita una firma con equipo de desarrollo) o, si no está disponible, el llavero clásico.
    /// Con una firma ad-hoc (sin cuenta de desarrollador) el moderno rechaza guardar y las contraseñas se perdían al actualizar la app.
    private static func query(_ account: String, modern: Bool) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        if modern { q[kSecUseDataProtectionKeychain as String] = true }
        return q
    }

    static func set(_ value: String, account: String) {
        delete(account: account)
        guard !value.isEmpty else { return }
        var modern = query(account, modern: true)
        modern[kSecValueData as String] = Data(value.utf8)
        modern[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(modern as CFDictionary, nil) == errSecSuccess { return }
        var classic = query(account, modern: false)
        classic[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(classic as CFDictionary, nil)
    }

    static func get(account: String) -> String? {
        for modern in [true, false] {
            var q = query(account, modern: modern)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
               let text = String(data: data, encoding: .utf8) { return text }
        }
        return nil
    }

    static func delete(account: String) {
        SecItemDelete(query(account, modern: true) as CFDictionary)
        SecItemDelete(query(account, modern: false) as CFDictionary)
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
        // Limpia duplicados idénticos (mismo servidor, usuario, protocolo y puerto) creados al pulsar «+» varias veces.
        var seen: [String: Site] = [:]
        var unique: [Site] = []
        var changed = false
        for site in decoded {
            let key = "\(site.protocolType.rawValue)|\(site.host)|\(site.port)|\(site.username)|\(site.name)"
            if let kept = seen[key] {
                if Keychain.password(for: kept) == nil, let pw = Keychain.password(for: site) { Keychain.setPassword(pw, for: kept) }
                Keychain.deleteAll(for: site)
                changed = true
            } else {
                seen[key] = site
                unique.append(site)
            }
        }
        sites = unique
        if changed { save() }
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

    func markUsed(_ id: UUID) {
        guard let i = sites.firstIndex(where: { $0.id == id }) else { return }
        sites[i].lastUsed = Date()
        save()
    }

    func duplicate(_ site: Site) -> Site {
        var copy = site
        copy.id = UUID()
        copy.name = site.displayName + " " + String(localized: "(copia)")
        if let pw = Keychain.password(for: site) { Keychain.setPassword(pw, for: copy) }
        if let kp = Keychain.passphrase(for: site) { Keychain.setPassphrase(kp, for: copy) }
        upsert(copy)
        return copy
    }
}
