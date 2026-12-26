import SwiftUI

@main
struct ZarpaFTPApp: App {
    @StateObject private var sites = SiteStore.shared
    @StateObject private var settings = AppSettings.shared
    @StateObject private var access = AccessManager.shared

    init() {
        DispatchQueue.main.async { UpdateChecker.checkInBackground() }
        if FeatureFlags.proTools {
            DispatchQueue.main.async {
                LicenseStore.shared.whenAllowed {
                    BackupManager.shared.startScheduler()
                    MonitorManager.shared.start()
                }
            }
        }
        if FeatureFlags.workflowTools {
            NSWindow.allowsAutomaticWindowTabbing = true
            DispatchQueue.main.async { LicenseStore.shared.whenAllowed { WatchManager.shared.startEnabled() } }
        }
    }

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(sites)
                .environmentObject(settings)
                .environmentObject(access)
                .requiresLicense()
                .frame(minWidth: 900, minHeight: 560)
        }
        .handlesExternalEvents(matching: ["*"])
        .defaultSize(width: 1180, height: 760)
        .commands { AppCommands() }

        Window("Ayuda de ZarpaFTP", id: "help") {
            HelpView()
        }
        .defaultSize(width: 860, height: 600)

        Window("Copias de seguridad", id: "backup") {
            BackupView()
                .environmentObject(settings)
                .requiresLicense()
        }
        .defaultSize(width: 980, height: 700)
        .commandsRemoved()

        Window("Monitor de webs", id: "monitor") {
            MonitorView()
                .environmentObject(settings)
                .requiresLicense()
        }
        .defaultSize(width: 920, height: 640)
        .commandsRemoved()

        Window("Despliegues", id: "deploy") {
            DeployView()
                .environmentObject(settings)
                .requiresLicense()
        }
        .defaultSize(width: 940, height: 660)
        .commandsRemoved()

        Window("Carpetas vigiladas", id: "watch") {
            WatchView()
                .environmentObject(settings)
                .requiresLicense()
        }
        .defaultSize(width: 900, height: 640)
        .commandsRemoved()

        // SwiftUI llama al setter mientras actualiza la escena; publicar el cambio en ese
        // momento está prohibido y provoca un cierre inesperado. Se aplaza al siguiente ciclo.
        MenuBarExtra(isInserted: Binding(get: { FeatureFlags.proTools && settings.showMenuBar },
                                         set: { newValue in
            guard FeatureFlags.proTools, settings.showMenuBar != newValue else { return }
            DispatchQueue.main.async { settings.showMenuBar = newValue }
        })) {
            MonitorMenuContent()
        } label: {
            MonitorMenuLabel()
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(settings)
                .environmentObject(access)
        }
    }
}

struct AppCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedObject private var session: ConnectionSession?

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("Acerca de ZarpaFTP") { AppInfo.showAboutPanel() }
            Button("Buscar actualizaciones…") { UpdateChecker.checkManually() }
            if LicenseStore.isStoreBuild {
                Button("Comprar ZarpaFTP…") { LicenseStore.shared.showPurchase = true }
            }
        }

        CommandGroup(replacing: .help) {
            Button("Ayuda de ZarpaFTP") { openWindow(id: "help") }
                .shortcut(.help)
            Button("Bienvenida…") {
                NotificationCenter.default.post(name: .showWelcomeRequested, object: nil)
            }
            Divider()
            Link("Sitio web de ZarpaFTP", destination: AppInfo.webURL)
            Link("Soporte", destination: AppInfo.supportURL)
            Link("Política de privacidad", destination: AppInfo.privacyURL)
            Link("X (@davidvaz1999)", destination: AppInfo.xURL)
        }

        CommandMenu("Conexión") {
            Button("Gestor de sitios…") { session?.showSiteManager = true }
                .shortcut(.siteManager)
                .disabled(session == nil)
            Button("Importar sitios…") { SiteImport.run() }
            Button("Desconectar") { Task { await session?.disconnect() } }
                .shortcut(.disconnect)
                .disabled(session == nil || session?.state == .disconnected)
        }

        if FeatureFlags.proTools {
            CommandMenu("Herramientas") {
                Button("Copias de seguridad…") { openWindow(id: "backup") }
                    .shortcut(.backups)
                Button("Monitor de webs…") { openWindow(id: "monitor") }
                    .shortcut(.monitor)
            }
        }

        if FeatureFlags.workflowTools {
            CommandMenu("Flujo de trabajo") {
                Button("Nueva pestaña") { NSApp.sendAction(NSSelectorFromString("newWindowForTab:"), to: nil, from: nil) }
                    .shortcut(.newTab)
                Button("Buscar en el servidor…") { session?.showSearch = true }
                    .shortcut(.search)
                    .disabled(session?.isConnected != true)
                Divider()
                Button("Carpetas vigiladas…") { openWindow(id: "watch") }
                    .shortcut(.watch)
            }
        }

        if FeatureFlags.deployTools {
            CommandMenu("Servidor") {
                Button("Despliegues…") { openWindow(id: "deploy") }
                    .shortcut(.deploy)
                Button("Terminal SSH…") { session?.showTerminal = true }
                    .shortcut(.terminal)
                    .disabled(session?.isConnected != true)
            }
        }

        CommandMenu("Archivos") {
            Button("Subir seleccionados") { session?.uploadSelected() }
                .shortcut(.upload)
                .disabled(session?.isConnected != true)
            Button("Descargar seleccionados") { session?.downloadSelected() }
                .shortcut(.download)
                .disabled(session?.isConnected != true)
            Divider()
            Button("Sincronizar carpetas…") { session?.showSync = true }
                .shortcut(.sync)
                .disabled(session?.isConnected != true)
            Button("Actualizar") {
                session?.local.reload()
                session?.remote.reload()
            }
            .shortcut(.refreshAll)
            .disabled(session == nil)
        }
    }
}
