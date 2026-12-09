import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var access: AccessManager
    @State private var knownHosts = KnownHostsStore.shared.all

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            transfers.tabItem { Label("Transferencias", systemImage: "arrow.up.arrow.down") }
            security.tabItem { Label("Seguridad", systemImage: "lock.shield") }
        }
        .frame(width: 520, height: 360)
    }

    private var general: some View {
        Form {
            Toggle("Mostrar archivos ocultos", isOn: $settings.showHiddenFiles)
            Toggle("Pedir confirmación antes de eliminar", isOn: $settings.confirmDelete)
            Section("Carpetas a las que ZarpaFTP tiene acceso") {
                if access.grantedFolders.isEmpty {
                    Text("Ninguna todavía. Se te pedirá permiso al navegar por tus carpetas.")
                        .foregroundStyle(.secondary)
                }
                ForEach(access.grantedFolders, id: \.path) { url in
                    HStack {
                        Text(url.path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Quitar") { access.revoke(url) }
                    }
                }
                Button("Añadir carpeta…") { access.requestAccess() }
            }
        }
        .formStyle(.grouped)
    }

    private var transfers: some View {
        Form {
            Stepper(value: $settings.parallelTransfers, in: 1...8) {
                Text("Transferencias simultáneas: \(settings.parallelTransfers)")
            }
            Picker("Si el archivo ya existe", selection: $settings.existingFilePolicy) {
                ForEach(ExistingFilePolicy.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Conservar la fecha de modificación al descargar", isOn: $settings.preserveModificationDates)
            Text("Cada transferencia simultánea usa su propia conexión. Algunos servidores limitan el número de conexiones por usuario.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private var security: some View {
        Form {
            Section("Servidores SFTP de confianza") {
                if knownHosts.isEmpty {
                    Text("Aún no has confiado en ningún servidor.").foregroundStyle(.secondary)
                }
                ForEach(knownHosts, id: \.id) { host in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(host.id)
                            Text(host.fingerprint).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Olvidar") {
                            KnownHostsStore.shared.forget(host.id)
                            knownHosts = KnownHostsStore.shared.all
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { knownHosts = KnownHostsStore.shared.all }
    }
}
