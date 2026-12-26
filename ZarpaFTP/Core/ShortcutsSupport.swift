import AppIntents
import Foundation

/// Acciones para la app Atajos (1.6). Solo se muestran si la función está activada.
struct RunBackupIntent: AppIntent {
    static var title: LocalizedStringResource = "Ejecutar una copia de seguridad"
    static var description = IntentDescription("Lanza ahora una copia de seguridad de ZarpaFTP.")
    static var openAppWhenRun: Bool = true
    static var isDiscoverable: Bool { FeatureFlags.shortcutTools }

    @Parameter(title: "Nombre de la copia")
    var name: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await LicenseStore.shared.refresh()
        guard LicenseStore.shared.isAllowed else {
            return .result(dialog: IntentDialog(stringLiteral: String(localized: "Necesitas la versión completa de ZarpaFTP.")))
        }
        let manager = BackupManager.shared
        guard let job = manager.jobs.first(where: { $0.displayName.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            return .result(dialog: IntentDialog(stringLiteral: String(localized: "No encuentro ninguna copia con ese nombre.")))
        }
        manager.runNow(job)
        return .result(dialog: IntentDialog(stringLiteral: String(localized: "Copia iniciada.")))
    }
}

struct CheckWebsitesIntent: AppIntent {
    static var title: LocalizedStringResource = "Comprobar mis webs"
    static var description = IntentDescription("Comprueba todas las webs del monitor y dice cuántas están caídas.")
    static var openAppWhenRun: Bool = true
    static var isDiscoverable: Bool { FeatureFlags.shortcutTools }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        await LicenseStore.shared.refresh()
        guard LicenseStore.shared.isAllowed else {
            return .result(value: 0, dialog: IntentDialog(stringLiteral: String(localized: "Necesitas la versión completa de ZarpaFTP.")))
        }
        let monitor = MonitorManager.shared
        for site in monitor.sites where !site.paused { await monitor.check(site) }
        let down = monitor.downCount
        let text = down == 0 ? String(localized: "Todas las webs funcionan.") : String(localized: "\(down) webs no responden.")
        return .result(value: down, dialog: IntentDialog(stringLiteral: text))
    }
}
