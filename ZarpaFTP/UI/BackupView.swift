import SwiftUI

struct BackupView: View {
    @ObservedObject private var manager = BackupManager.shared
    @ObservedObject private var sites = SiteStore.shared
    @EnvironmentObject private var settings: AppSettings
    @State private var selection: UUID?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(manager.jobs) { job in
                    BackupRow(job: job, running: manager.progress[job.id] != nil)
                        .tag(job.id)
                        .contextMenu {
                            Button("Copiar ahora") { manager.runNow(job) }
                            Divider()
                            Button("Eliminar copia programada", role: .destructive) {
                                if selection == job.id { selection = nil }
                                manager.remove(job)
                            }
                        }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
            .overlay {
                if manager.jobs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "externaldrive.badge.timemachine").font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("Aún no hay copias de seguridad").font(.headline)
                        Text("Crea una con el botón +").foregroundStyle(.secondary).font(.callout)
                    }
                }
            }
            .toolbar {
                ToolbarItem {
                    Button { selection = manager.newJob().id } label: { Label("Nueva copia", systemImage: "plus") }
                        .help("Nueva copia")
                }
            }
        } detail: {
            if let id = selection, manager.jobs.contains(where: { $0.id == id }) {
                BackupDetail(jobID: id).id(id)
            } else {
                Text("Elige una copia o crea una nueva").foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .tint(settings.theme.color)
        .onAppear {
            manager.startScheduler()
            if selection == nil { selection = manager.jobs.first?.id }
        }
    }
}

private struct BackupRow: View {
    let job: BackupJob
    let running: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: running ? "arrow.triangle.2.circlepath" : (job.lastOK == false ? "exclamationmark.triangle.fill" : "externaldrive.fill"))
                .foregroundStyle(job.lastOK == false ? Color.orange : Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.displayName).lineLimit(1)
                Text(running ? String(localized: "Copiando…")
                     : (job.lastRun.map { Format.dateFormatter.string(from: $0) } ?? String(localized: "Nunca ejecutada")))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Detalle

private struct BackupDetail: View {
    let jobID: UUID
    @ObservedObject private var manager = BackupManager.shared
    @ObservedObject private var sites = SiteStore.shared
    @State private var dumpCommand = ""
    @State private var restoreCommand = ""
    @State private var restoring: BackupSnapshot?
    @State private var deleting: BackupSnapshot?

    private var binding: Binding<BackupJob> {
        Binding(get: { manager.jobs.first { $0.id == jobID } ?? BackupJob() },
                set: { manager.upsert($0) })
    }
    private var job: BackupJob { binding.wrappedValue }
    private var selectedSite: Site? { sites.sites.first { $0.id == job.siteID } }
    private var sftpSelected: Bool { selectedSite.map { $0.protocolType == .sftp || $0.protocolType == .auto } ?? false }

    var body: some View {
        let b = binding
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                runCard
                GroupBox("Qué copiar") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Nombre", text: b.name)
                        Picker("Sitio", selection: b.siteID) {
                            Text("Elige un sitio").tag(UUID?.none)
                            ForEach(sites.sites) { s in Text(s.displayName).tag(UUID?.some(s.id)) }
                        }
                        TextField("Carpeta del servidor", text: b.remotePath, prompt: Text("/var/www/mi-web"))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Excluir (uno por línea)").font(.caption).foregroundStyle(.secondary)
                            TextEditor(text: b.excludes)
                                .font(.system(.callout, design: .monospaced))
                                .frame(height: 70)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                        }
                    }
                    .padding(8)
                }
                GroupBox("Dónde guardar y cuándo") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: "folder")
                            Text(job.destinationName.isEmpty ? String(localized: "Sin carpeta de destino") : job.destinationName)
                                .lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(job.destinationName.isEmpty ? .secondary : .primary)
                            Spacer()
                            Button("Elegir carpeta…") { chooseDestination(start: nil) }
                            Button("iCloud Drive…") { chooseDestination(start: ScopedFolder.iCloudDrive) }
                        }
                        Picker("Frecuencia", selection: b.schedule) {
                            ForEach(BackupSchedule.allCases) { Text($0.title).tag($0) }
                        }
                        Stepper(value: b.keep, in: 1...90) { Text("Conservar las últimas \(job.keep) copias") }
                        Toggle("Activada", isOn: b.enabled)
                        Text("Las copias programadas se hacen mientras ZarpaFTP esté abierto. Puedes activar «Abrir al iniciar sesión» en Ajustes > Herramientas.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(8)
                }
                if FeatureFlags.integrationTools { MirrorBox(jobID: job.id) }
                GroupBox("Base de datos (opcional)") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Incluir una copia de la base de datos", isOn: b.includeDatabase)
                        if job.includeDatabase {
                            if !sftpSelected {
                                Label("Solo funciona con sitios SFTP (SSH).", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange).font(.callout)
                            }
                            Text("Comando que vuelca la base de datos (se ejecuta en el servidor)").font(.caption).foregroundStyle(.secondary)
                            TextField("", text: $dumpCommand, prompt: Text("mysqldump -u usuario -p'clave' base | gzip"))
                                .font(.system(.callout, design: .monospaced))
                                .onChange(of: dumpCommand) { _, v in Keychain.set(v, account: job.dumpAccount) }
                            Text("Comando para restaurarla. Usa {file} para el archivo de la copia").font(.caption).foregroundStyle(.secondary)
                            TextField("", text: $restoreCommand, prompt: Text("gunzip -c {file} | mysql -u usuario -p'clave' base"))
                                .font(.system(.callout, design: .monospaced))
                                .onChange(of: restoreCommand) { _, v in Keychain.set(v, account: job.restoreAccount) }
                            Menu("Plantillas") {
                                Button("MySQL / MariaDB") {
                                    dumpCommand = "mysqldump --single-transaction -u USUARIO -p'CLAVE' BASE | gzip"
                                    restoreCommand = "gunzip -c {file} | mysql -u USUARIO -p'CLAVE' BASE"
                                }
                                Button("PostgreSQL") {
                                    dumpCommand = "PGPASSWORD='CLAVE' pg_dump -U USUARIO BASE | gzip"
                                    restoreCommand = "gunzip -c {file} | PGPASSWORD='CLAVE' psql -U USUARIO BASE"
                                }
                            }
                            .fixedSize()
                            Text("El comando se guarda en el Llavero de macOS, no en un archivo.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                }
                historySection
            }
            .padding(20)
        }
        .onAppear {
            dumpCommand = Keychain.get(account: job.dumpAccount) ?? ""
            restoreCommand = Keychain.get(account: job.restoreAccount) ?? ""
            manager.refreshSnapshots(for: job)
        }
        .sheet(item: $restoring) { snap in
            RestoreSheet(job: job, snapshot: snap) { restoring = nil }
        }
        .confirmationDialog("¿Eliminar esta copia?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { snap in
            Button("Eliminar", role: .destructive) { manager.deleteSnapshot(snap, of: job) }
            Button("Cancelar", role: .cancel) {}
        } message: { _ in Text("Esta acción no se puede deshacer.") }
    }

    // MARK: Ejecución

    private var runCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if let p = manager.progress[jobID] {
                    HStack {
                        Text(p.phase).font(.headline)
                        Spacer()
                        Button("Cancelar") { manager.cancel(job) }
                    }
                    if let f = p.fraction { ProgressView(value: f) } else { ProgressView().progressViewStyle(.linear) }
                    HStack {
                        if p.total > 0 { Text("\(p.done) de \(p.total) archivos") }
                        if p.bytes > 0 { Text(Format.bytes(p.bytes)) }
                        Spacer()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if !p.current.isEmpty {
                        Text(p.current).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(job.lastRun.map { String(localized: "Última copia: \(Format.dateFormatter.string(from: $0))") } ?? String(localized: "Aún no se ha hecho ninguna copia"))
                                .font(.headline)
                            if !job.lastMessage.isEmpty {
                                Text(job.lastMessage).font(.callout).foregroundStyle(job.lastOK == false ? .orange : .secondary)
                            }
                        }
                        Spacer()
                        Button { manager.runNow(job) } label: { Label("Copiar ahora", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if let e = manager.lastError[jobID], !e.isEmpty {
                    Text(e).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                }
            }
            .padding(8)
        }
    }

    // MARK: Historial

    private var historySection: some View {
        GroupBox("Historial") {
            VStack(alignment: .leading, spacing: 0) {
                let snaps = manager.snapshotsByJob[jobID] ?? []
                if snaps.isEmpty {
                    Text("Todavía no hay copias guardadas.").foregroundStyle(.secondary).padding(8)
                }
                ForEach(snaps) { snap in
                    HStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Format.dateFormatter.string(from: snap.date))
                            Text(summary(snap)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restaurar…") { restoring = snap }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([snap.url]) } label: { Image(systemName: "folder") }
                            .help("Mostrar en Finder")
                        Button { deleting = snap } label: { Image(systemName: "trash") }
                            .help("Eliminar")
                    }
                    .padding(.vertical, 6).padding(.horizontal, 8)
                    Divider()
                }
            }
        }
    }

    private func summary(_ s: BackupSnapshot) -> String {
        var parts = [String(localized: "\(s.manifest.fileCount) archivos"), Format.bytes(s.manifest.totalBytes)]
        if s.manifest.hasDatabase { parts.append(String(localized: "con base de datos")) }
        if !s.manifest.warnings.isEmpty { parts.append(String(localized: "\(s.manifest.warnings.count) avisos")) }
        return parts.joined(separator: " · ")
    }

    private func chooseDestination(start: URL?) {
        guard let url = ScopedFolder.choose(message: String(localized: "Elige dónde guardar las copias"), startingAt: start),
              let data = ScopedFolder.bookmark(for: url) else { return }
        var j = job
        j.destinationBookmark = data
        j.destinationName = url.path
        manager.upsert(j)
        manager.refreshSnapshots(for: j)
    }
}

// MARK: - Restaurar

private struct RestoreSheet: View {
    let job: BackupJob
    let snapshot: BackupSnapshot
    let close: () -> Void
    @State private var target = ""
    @State private var files = true
    @State private var database = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Restaurar la copia del \(Format.dateFormatter.string(from: snapshot.date))").font(.headline)
            Toggle("Archivos", isOn: $files)
            if files {
                TextField("Carpeta del servidor donde restaurar", text: $target)
                    .font(.system(.body, design: .monospaced))
                Label("Se sobrescribirán los archivos que ya existan. Los archivos que hayas creado después de la copia no se borran.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if snapshot.manifest.hasDatabase {
                Toggle("Base de datos", isOn: $database)
                if database {
                    Label("Se ejecutará el comando de restauración que configuraste. Reemplaza el contenido actual de la base de datos.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { close() }
                Button("Restaurar", role: .destructive) {
                    BackupManager.shared.restore(snapshot, of: job, target: target, files: files, database: database)
                    close()
                }
                .disabled(!files && !database || (files && target.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear { target = job.remotePath; database = false }
    }
}


// MARK: - Copia en la nube (1.5)

private struct MirrorBox: View {
    let jobID: UUID
    @ObservedObject private var store = MirrorStore.shared
    @State private var secret = ""
    @State private var loaded = false

    var body: some View {
        let cfg = Binding(get: { store.config(jobID) }, set: { store.configs[jobID] = $0 })
        GroupBox("Copia en la nube (opcional)") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Subir cada copia también a la nube", isOn: cfg.enabled)
                if cfg.wrappedValue.enabled {
                    Picker("Servicio", selection: cfg.kind) {
                        ForEach(MirrorConfig.Kind.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Dirección del servicio", text: cfg.endpoint, prompt: Text(cfg.wrappedValue.kind == .s3 ? "https://s3.eu-west-1.amazonaws.com" : "https://nube.ejemplo.com/remote.php/dav/files/usuario"))
                    if cfg.wrappedValue.kind == .s3 {
                        HStack {
                            TextField("Bucket", text: cfg.bucket)
                            TextField("Región", text: cfg.region, prompt: Text("auto"))
                        }
                    }
                    TextField("Carpeta en la nube (opcional)", text: cfg.prefix, prompt: Text("zarpaftp"))
                    TextField(cfg.wrappedValue.kind == .s3 ? "Clave de acceso" : "Usuario", text: cfg.accessKey)
                    SecureField(cfg.wrappedValue.kind == .s3 ? "Clave secreta" : "Contraseña", text: $secret)
                        .onChange(of: secret) { _, v in if loaded { store.setSecret(v, jobID) } }
                    HStack {
                        Button("Probar conexión") { store.test(jobID) }.disabled(store.running.contains(jobID))
                        if store.running.contains(jobID) { ProgressView().controlSize(.small) }
                        if let s = store.status[jobID] { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    Text("Se sube una copia sin cifrar de la última instantánea. Las claves se guardan en el Llavero.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(8)
        }
        .onAppear { secret = store.secret(jobID); loaded = true }
    }
}
