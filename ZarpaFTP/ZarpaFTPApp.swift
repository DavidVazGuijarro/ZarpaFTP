import SwiftUI

@main
struct ZarpaFTPApp: App {
    @StateObject private var sites = SiteStore.shared
    @StateObject private var settings = AppSettings.shared
    @StateObject private var access = AccessManager.shared

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(sites)
                .environmentObject(settings)
                .environmentObject(access)
                .frame(minWidth: 900, minHeight: 560)
        }
        .defaultSize(width: 1180, height: 760)
        .commands { AppCommands() }

        Window("Ayuda de ZarpaFTP", id: "help") {
            HelpView()
        }
        .defaultSize(width: 860, height: 600)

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
        }

        CommandGroup(replacing: .help) {
            Button("Ayuda de ZarpaFTP") { openWindow(id: "help") }
                .keyboardShortcut("?", modifiers: .command)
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
                .keyboardShortcut("k", modifiers: .command)
                .disabled(session == nil)
            Button("Desconectar") { Task { await session?.disconnect() } }
                .keyboardShortcut("d", modifiers: [.command, .option])
                .disabled(session == nil || session?.state == .disconnected)
        }

        CommandMenu("Archivos") {
            Button("Subir seleccionados") { session?.uploadSelected() }
                .keyboardShortcut("u", modifiers: .command)
                .disabled(session?.isConnected != true)
            Button("Descargar seleccionados") { session?.downloadSelected() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(session?.isConnected != true)
            Divider()
            Button("Sincronizar carpetas…") { session?.showSync = true }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(session?.isConnected != true)
            Button("Actualizar") {
                session?.local.reload()
                session?.remote.reload()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(session == nil)
        }
    }
}
