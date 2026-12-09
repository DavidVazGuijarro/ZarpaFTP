import Foundation

/// Interruptores de funciones.
///
/// Para lanzar la 1.2.0 basta con poner `proToolsInRelease` a `true`
/// (y subir la versión a 1.2.0 en el proyecto).
/// En las compilaciones Debug (las que haces desde Xcode con ▶) las
/// herramientas siempre están activas, para que puedas probarlas.
enum FeatureFlags {
    /// Copias de seguridad programadas + monitor de webs, en la versión de la App Store.
    static let proToolsInRelease = true

    /// 1.3.0: carpeta vigilada, buscar en el servidor, pestañas, horario de límites y conflictos al editar.
    static let workflowToolsInRelease = true

    static var workflowTools: Bool {
        #if DEBUG
        return true
        #else
        return workflowToolsInRelease
        #endif
    }

    /// 1.4.0: desplegar con un clic (con deshacer), comandos tras subir y terminal SSH.
    static let deployToolsInRelease = true

    static var deployTools: Bool {
        #if DEBUG
        return true
        #else
        return deployToolsInRelease
        #endif
    }

    /// 1.5.0: copias en la nube (S3, B2, R2, WebDAV), comprobaciones extra e informes PDF.
    static let integrationToolsInRelease = true

    static var integrationTools: Bool {
        #if DEBUG
        return true
        #else
        return integrationToolsInRelease
        #endif
    }

    /// 1.6.0: acciones para la app Atajos.
    static let shortcutToolsInRelease = true

    static var shortcutTools: Bool {
        #if DEBUG
        return true
        #else
        return shortcutToolsInRelease
        #endif
    }

    /// Recomendación de Órbita en Ayuda. Activa desde la 1.0.0.
    static let orbitaPromoInRelease = true

    static var orbitaPromo: Bool {
        #if DEBUG
        return true
        #else
        return orbitaPromoInRelease
        #endif
    }

    /// Recomendación de Órbita en la Ayuda (activa desde la 1.0.0).
    static let orbitaPromoInRelease = true

    static var orbitaPromo: Bool {
        #if DEBUG
        return true
        #else
        return orbitaPromoInRelease
        #endif
    }

    static var proTools: Bool {
        #if DEBUG
        return true
        #else
        return proToolsInRelease
        #endif
    }
}
