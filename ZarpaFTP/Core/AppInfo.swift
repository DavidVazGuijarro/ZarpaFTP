import Foundation

/// Datos públicos del proyecto.
enum AppInfo {
    static let webURL = URL(string: "https://davidvazguijarro.es/zarpaftp")!
    static let privacyURL = URL(string: "https://davidvazguijarro.es/zarpaftp/privacidad")!
    static let supportURL = URL(string: "https://davidvazguijarro.es/zarpaftp/soporte")!
    static let xHandle = "@davidvaz1999"
    static let xURL = URL(string: "https://x.com/davidvaz1999")!
    static let author = "David Vaz Guijarro"
    /// Web de Órbita (cambia esta dirección por la definitiva).
    static let orbitaURL = URL(string: "https://davidvazguijarro.es/orbita")!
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
        line("davidvazguijarro.es/zarpaftp", link: webURL)
        line(String(localized: "Política de privacidad"), link: privacyURL, newline: false)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
