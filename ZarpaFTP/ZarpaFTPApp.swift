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
        .commands {
            CommandGroup(replacing: .help) {
                Link("Sitio web de ZarpaFTP", destination: URL(string: "https://davidvazguijarro.es")!)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(settings)
                .environmentObject(access)
        }
    }
}
