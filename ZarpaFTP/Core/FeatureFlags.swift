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

    /// Recomendación de Órbita en la Ayuda (activa desde la 1.0.0).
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
