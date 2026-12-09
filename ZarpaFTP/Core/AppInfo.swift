import Foundation

/// Datos públicos del proyecto.
enum AppInfo {
    static let webURL = URL(string: "https://davidvazguijarro.es/proyectos/zarpaftp/")!
    static let privacyURL = URL(string: "https://davidvazguijarro.es/proyectos/zarpaftp/privacidad")!
    static let supportURL = URL(string: "https://davidvazguijarro.es/proyectos/zarpaftp/soporte")!
    static let xHandle = "@davidvaz1999"
    static let xURL = URL(string: "https://x.com/davidvaz1999")!
    static let author = "David Vaz Guijarro"
    /// Web de Órbita.
    static let orbitaURL = URL(string: "https://davidvazguijarro.es/proyectos/orbita/")!
}

import AppKit

extension AppInfo {
    /// Panel estándar "Acerca de" con X y la web del proyecto.
    @MainActor
    static func showAboutPanel() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacing = 4
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        let credits = NSMutableAttributedString()
        func line(_ text: String, link: URL? = nil, newline: Bool = true) {
            var attrs = base
            if let link { attrs[.link] = link }
            credits.append(NSAttributedString(string: text + (newline ? "\n" : ""), attributes: attrs))
        }
        line(String(localized: "Creado por \(author)"))
        line("X: \(xHandle)", link: xURL)
        line("davidvazguijarro.es/proyectos/zarpaftp", link: webURL)
        line(String(localized: "Política de privacidad"), link: privacyURL, newline: false)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}

// MARK: - Avisos de actualización (Mac App Store)

/// Consulta a Apple (iTunes Lookup) si hay una versión nueva en la Mac App Store y avisa.
/// Solo se envía el identificador del paquete y el país; nunca datos personales.
@MainActor
enum UpdateChecker {
    private static let lastCheckKey = "zarpaftp.update.lastCheck"
    private static let skippedKey = "zarpaftp.update.skipped"
    private static let appName = "ZarpaFTP"

    private struct Release { let version: String; let url: URL }
    private enum Outcome { case newer(Release), upToDate, failed }

    static var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0" }

    /// Al iniciar: como mucho una vez al día y sin repetir una versión que el usuario ha omitido.
    static func checkInBackground() {
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        guard Date().timeIntervalSince1970 - last > 86_400 else { return }
        Task {
            try? await Task.sleep(for: .seconds(6))
            await run(manual: false)
        }
    }

    /// Menú «Buscar actualizaciones…».
    static func checkManually() {
        Task { await run(manual: true) }
    }

    private static func run(manual: Bool) async {
        let outcome = await fetch()
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
        switch outcome {
        case .newer(let release):
            if !manual, UserDefaults.standard.string(forKey: skippedKey) == release.version { return }
            offer(release)
        case .upToDate:
            if manual { inform(String(localized: "\(appName) está al día"), String(localized: "Tienes la última versión (\(currentVersion)).")) }
        case .failed:
            if manual { inform(String(localized: "No se pudo buscar actualizaciones"), String(localized: "Comprueba tu conexión a internet e inténtalo de nuevo.")) }
        }
    }

    private static func fetch() async -> Outcome {
        var parts = URLComponents(string: "https://itunes.apple.com/lookup")
        parts?.queryItems = [URLQueryItem(name: "bundleId", value: Bundle.main.bundleIdentifier ?? ""),
                             URLQueryItem(name: "country", value: (Locale.current.region?.identifier ?? "ES").lowercased())]
        guard let url = parts?.url else { return .failed }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failed }
        // Sin resultados: la app todavía no está publicada en esa tienda.
        guard let first = (json["results"] as? [[String: Any]])?.first,
              let version = first["version"] as? String,
              let text = first["trackViewUrl"] as? String, let link = URL(string: text),
              link.scheme == "https", let host = link.host, host.hasSuffix("apple.com") else { return .upToDate }
        return isNewer(version) ? .newer(Release(version: version, url: link)) : .upToDate
    }

    private static func numbers(_ version: String) -> [Int] {
        var parts = version.split(separator: ".").map { Int($0) ?? 0 }
        while parts.count < 3 { parts.append(0) }
        return parts
    }

    private static func isNewer(_ remote: String) -> Bool {
        let r = numbers(remote), l = numbers(currentVersion)
        return r != l && r.lexicographicallyPrecedes(l) == false
    }

    private static func offer(_ release: Release) {
        let alert = NSAlert()
        alert.messageText = String(localized: "\(appName) \(release.version) está disponible")
        alert.informativeText = String(localized: "Estás usando la versión \(currentVersion).")
        alert.addButton(withTitle: String(localized: "Ver en la App Store"))
        alert.addButton(withTitle: String(localized: "Más tarde"))
        alert.addButton(withTitle: String(localized: "Omitir esta versión"))
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(release.url)
        case .alertThirdButtonReturn: UserDefaults.standard.set(release.version, forKey: skippedKey)
        default: break
        }
    }

    private static func inform(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
