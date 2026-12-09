import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var access: AccessManager
    @Environment(\.openWindow) private var openWindow
    @State private var knownHosts = KnownHostsStore.shared.all

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            appearance.tabItem { Label("Apariencia", systemImage: "paintpalette") }
            transfers.tabItem { Label("Transferencias", systemImage: "arrow.up.arrow.down") }
            if FeatureFlags.proTools {
                tools.tabItem { Label("Herramientas", systemImage: "wrench.and.screwdriver") }
            }
            security.tabItem { Label("Seguridad", systemImage: "lock.shield") }
        }
        .frame(width: 560, height: 460)
        .tint(settings.theme.color)
        .preferredColorScheme(settings.appearance.colorScheme)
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
            Section("Ayuda") {
                HStack {
                    Button("Abrir la ayuda") { openWindow(id: "help") }
                    Button("Ver la bienvenida") {
                        settings.hasSeenWelcome = false
                        NotificationCenter.default.post(name: .showWelcomeRequested, object: nil)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var tools: some View {
        Form {
            Section("Monitor y copias") {
                Toggle("Mostrar el monitor en la barra de menús", isOn: $settings.showMenuBar)
                Toggle("Abrir ZarpaFTP al iniciar sesión", isOn: $settings.launchAtLogin)
                Text("Las copias programadas y las comprobaciones del monitor se hacen mientras ZarpaFTP esté abierto. Con la apertura al iniciar sesión, siguen funcionando sin que tengas que acordarte.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if FeatureFlags.integrationTools { TelegramSettings() }
            Section {
                HStack {
                    Button("Copias de seguridad…") { openWindow(id: "backup") }
                    Button("Monitor de webs…") { openWindow(id: "monitor") }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var appearance: some View {
        Form {
            Section {
                AppearanceControls()
                    .padding(.vertical, 6)
            }
            Section {
                Text("El tema de color afecta a botones, interruptores, barras de progreso e iconos de la app. El color de selección de las listas sigue el color de acento de macOS (Ajustes del Sistema > Apariencia).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
            Section("Límite de velocidad") {
                LabeledContent("Subida") {
                    HStack(spacing: 6) {
                        TextField("", value: $settings.uploadLimitKB, format: .number)
                            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 90)
                        Text("KB/s")
                    }
                }
                LabeledContent("Bajada") {
                    HStack(spacing: 6) {
                        TextField("", value: $settings.downloadLimitKB, format: .number)
                            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 90)
                        Text("KB/s")
                    }
                }
                Text("0 significa sin límite. El límite se reparte entre las transferencias simultáneas.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if FeatureFlags.workflowTools {
                Section("Horario de límites") {
                    Toggle("Usar otros límites en una franja horaria", isOn: $settings.scheduleEnabled)
                    if settings.scheduleEnabled {
                        Picker("Desde", selection: $settings.scheduleStartHour) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                        }
                        Picker("Hasta", selection: $settings.scheduleEndHour) {
                            ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                        }
                        LabeledContent("Subida") {
                            HStack(spacing: 6) {
                                TextField("", value: $settings.scheduleUploadKB, format: .number)
                                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 90)
                                Text("KB/s")
                            }
                        }
                        LabeledContent("Bajada") {
                            HStack(spacing: 6) {
                                TextField("", value: $settings.scheduleDownloadKB, format: .number)
                                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 90)
                                Text("KB/s")
                            }
                        }
                        Text("Dentro de la franja se usan estos límites; fuera, los de arriba. Útil para no saturar la conexión en horas de trabajo.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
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

extension Notification.Name {
    /// Los Ajustes piden a la ventana activa que muestre la bienvenida.
    static let showWelcomeRequested = Notification.Name("es.davidvazguijarro.zarpaftp.showWelcome")
}


// MARK: - Avisos por Telegram (1.5)

private struct TelegramSettings: View {
    @State private var token = TelegramAlerts.token
    @State private var chat = TelegramAlerts.chatID
    @State private var result: String?
    @State private var sending = false

    var body: some View {
        Section("Avisos por Telegram") {
            SecureField("Token del bot", text: $token).onChange(of: token) { _, v in TelegramAlerts.token = v }
            TextField("ID del chat", text: $chat).onChange(of: chat) { _, v in TelegramAlerts.chatID = v }
            HStack {
                Button("Enviar prueba") {
                    sending = true; result = nil
                    Task {
                        let err = await TelegramAlerts.send(token: token, chat: chat, text: String(localized: "ZarpaFTP: aviso de prueba"))
                        result = err ?? String(localized: "Enviado.")
                        sending = false
                    }
                }
                .disabled(token.isEmpty || chat.isEmpty || sending)
                if let result { Text(result).font(.caption).foregroundStyle(.secondary) }
            }
            Text("Crea un bot con @BotFather, copia su token y escríbele un mensaje. Cada notificación del monitor, las copias y los despliegues se reenviará también a ese chat.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
