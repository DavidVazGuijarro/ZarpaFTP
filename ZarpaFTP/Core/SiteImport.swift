import AppKit
import UniformTypeIdentifiers

/// Importa sitios desde un archivo XML de sitios exportados (`<Servers><Server>…`).
enum SiteImport {
    struct Entry {
        var site: Site
        var password: String?
        var passwordLocked: Bool
    }

    static func parse(_ data: Data) throws -> [Entry] {
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        return try document.nodes(forXPath: "//Server").compactMap { ($0 as? XMLElement).flatMap(entry) }
    }

    private static func entry(_ node: XMLElement) -> Entry? {
        func value(_ name: String) -> String {
            node.elements(forName: name).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let host = value("Host")
        guard !host.isEmpty else { return nil }

        var site = Site()
        site.host = host
        let port = Int(value("Port")) ?? 0
        switch value("Protocol") {
        case "1": site.protocolType = .sftp
        case "3": site.protocolType = .ftpsImplicit
        case "4": site.protocolType = .ftpsExplicit
        case "6": site.protocolType = .ftp
        case "", "0": site.protocolType = .auto
        default: return nil   // Servicios en la nube y otros protocolos que ZarpaFTP no usa.
        }
        if site.protocolType == .auto {
            site.port = port == 21 ? 0 : port
        } else {
            site.port = port > 0 ? port : site.protocolType.defaultPort
        }

        site.username = value("User")
        var password: String?
        var locked = false
        switch value("Logontype") {
        case "0":
            site.username = "anonymous"
            password = "anonymous@example.com"
        case "5":
            if site.protocolType == .sftp { site.auth = .privateKey }   // La clave hay que elegirla en el sitio.
        default:
            if let pass = node.elements(forName: "Pass").first, let text = pass.stringValue, !text.isEmpty {
                switch pass.attribute(forName: "encoding")?.stringValue {
                case nil: password = text
                case "base64": password = Data(base64Encoded: text).flatMap { String(data: $0, encoding: .utf8) }
                default: locked = true   // Cifrada con una contraseña maestra.
                }
            }
        }

        var names = [value("Name")]
        var parent = node.parent as? XMLElement
        while let folder = parent, folder.name == "Folder" {
            let title = folder.children?.first { $0.kind == .text }?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let title, !title.isEmpty { names.insert(title, at: 0) }
            parent = folder.parent as? XMLElement
        }
        site.name = names.filter { !$0.isEmpty }.joined(separator: " / ")
        site.initialRemotePath = remotePath(value("RemoteDir"))
        return Entry(site: site, password: password, passwordLocked: locked)
    }

    /// Formato «tipo longitudPrefijo [prefijo] longitud nombre…», p. ej. «1 0 3 var 3 www» = /var/www.
    static func remotePath(_ encoded: String) -> String {
        var rest = Substring(encoded)
        func number() -> Int? {
            let digits = rest.prefix { $0.isNumber }
            guard let n = Int(digits) else { return nil }
            rest = rest.dropFirst(digits.count)
            if rest.first == " " { rest = rest.dropFirst() }
            return n
        }
        func text(_ length: Int) -> String {
            let part = rest.prefix(length)
            rest = rest.dropFirst(part.count)
            if rest.first == " " { rest = rest.dropFirst() }
            return String(part)
        }
        guard number() != nil, let prefix = number() else { return "" }
        if prefix > 0 { _ = text(prefix) }
        var parts: [String] = []
        while !rest.isEmpty, let length = number() { parts.append(text(length)) }
        return parts.isEmpty ? "" : "/" + parts.joined(separator: "/")
    }

    private static func key(_ site: Site) -> String {
        "\(site.protocolType.rawValue)|\(site.host)|\(site.port)|\(site.username)|\(site.name)"
    }

    /// Pide el archivo, guarda los sitios nuevos y resume el resultado.
    @MainActor
    static func run(into target: SiteStore? = nil) {
        let store = target ?? .shared
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.xml]
        panel.message = String(localized: "Elige el archivo XML con tus sitios exportados.")
        panel.prompt = String(localized: "Importar")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let alert = NSAlert()
        if let data = try? Data(contentsOf: url), let entries = try? parse(data), !entries.isEmpty {
            var known = Set(store.sites.map(key))
            var added = 0, locked = 0, keys = 0
            for entry in entries where known.insert(key(entry.site)).inserted {
                store.upsert(entry.site)
                if let password = entry.password, !password.isEmpty { Keychain.setPassword(password, for: entry.site) }
                added += 1
                if entry.passwordLocked { locked += 1 }
                if entry.site.auth == .privateKey { keys += 1 }
            }
            alert.messageText = String(localized: "Sitios importados: \(added)")
            var details: [String] = []
            if entries.count > added { details.append(String(localized: "Ya los tenías: \(entries.count - added)")) }
            if locked > 0 { details.append(String(localized: "Con la contraseña cifrada, que tendrás que escribir: \(locked)")) }
            if keys > 0 { details.append(String(localized: "Con clave privada, que tendrás que elegir en el sitio: \(keys)")) }
            alert.informativeText = details.joined(separator: "\n")
        } else {
            alert.messageText = String(localized: "No se ha podido importar")
            alert.informativeText = String(localized: "El archivo no contiene sitios que ZarpaFTP pueda leer.")
        }
        alert.runModal()
    }
}
