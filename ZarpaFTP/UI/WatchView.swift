import SwiftUI

struct WatchView: View {
    @ObservedObject private var manager = WatchManager.shared
    @EnvironmentObject private var settings: AppSettings
    @State private var selection: UUID?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(manager.jobs) { job in
                    let st = manager.state(job.id)
                    HStack(spacing: 8) {
                        Image(systemName: st.running ? "eye.fill" : "eye.slash").foregroundStyle(st.running ? Color.green : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(job.displayName).lineLimit(1)
                            Text(st.running ? String(localized: "\(st.uploaded) archivos subidos") : String(localized: "Detenida"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(job.id)
                    .contextMenu {
                        Button("Eliminar", role: .destructive) {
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
                        Image(systemName: "eye").font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("Aún no vigilas ninguna carpeta").font(.headline)
                        Text("Crea una con el botón +").foregroundStyle(.secondary).font(.callout)
                    }
                }
            }
            .toolbar {
                ToolbarItem {
                    Button {
                        var j = WatchJob()
                        j.name = String(localized: "Nueva carpeta vigilada")
                        j.siteID = SiteStore.shared.sites.first?.id
                        manager.jobs.append(j)
                        selection = j.id
                    } label: { Label("Nueva carpeta vigilada", systemImage: "plus") }
                    .help("Nueva carpeta vigilada")
                }
            }
        } detail: {
            if let id = selection, manager.jobs.contains(where: { $0.id == id }) {
                WatchDetail(jobID: id).id(id)
            } else {
                Text("Elige una carpeta o crea una nueva").foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 820, minHeight: 540)
        .tint(settings.theme.color)
    }
}

private struct WatchDetail: View {
    let jobID: UUID
    @ObservedObject private var manager = WatchManager.shared
    @ObservedObject private var sites = SiteStore.shared

    private var binding: Binding<WatchJob> {
        Binding(get: { manager.jobs.first { $0.id == jobID } ?? WatchJob() },
                set: { new in if let i = manager.jobs.firstIndex(where: { $0.id == jobID }) { manager.jobs[i] = new } })
    }

    var body: some View {
        let b = binding
        let job = b.wrappedValue
        let st = manager.state(jobID)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GroupBox {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(st.running ? String(localized: "Vigilando") : String(localized: "Detenida")).font(.title3.bold())
                            Text(st.running ? String(localized: "Cada archivo que guardes se sube solo al servidor.")
                                 : String(localized: "Pulsa Iniciar para empezar a subir los cambios."))
                                .font(.callout).foregroundStyle(.secondary)
                            if let e = st.error { Text(e).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                        }
                        Spacer()
                        if st.running {
                            Button { var j = job; j.enabled = false; b.wrappedValue = j; manager.stop(job) } label: { Label("Detener", systemImage: "stop.fill") }
                        } else {
                            Button { var j = job; j.enabled = true; b.wrappedValue = j; manager.start(j) } label: { Label("Iniciar", systemImage: "play.fill") }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(8)
                }
                GroupBox("Qué vigilar") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Nombre", text: b.name)
                        HStack {
                            Image(systemName: "folder")
                            Text(job.localName.isEmpty ? String(localized: "Sin carpeta local") : job.localName)
                                .lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(job.localName.isEmpty ? .secondary : .primary)
                            Spacer()
                            Button("Elegir carpeta…") { chooseFolder() }
                        }
                        Picker("Sitio", selection: b.siteID) {
                            Text("Elige un sitio").tag(UUID?.none)
                            ForEach(sites.sites) { s in Text(s.displayName).tag(UUID?.some(s.id)) }
                        }
                        TextField("Carpeta del servidor", text: b.remotePath, prompt: Text("/var/www/mi-web"))
                        Toggle("Subir también lo que ya existe al empezar", isOn: b.uploadExisting)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Excluir (uno por línea)").font(.caption).foregroundStyle(.secondary)
                            TextEditor(text: b.excludes)
                                .font(.system(.callout, design: .monospaced))
                                .frame(height: 70)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                        }
                        Text("Los cambios se suben cuando el archivo deja de modificarse. No se borra nada en el servidor. Cambia la configuración y vuelve a pulsar Iniciar para aplicarla.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(8)
                }
                GroupBox("Actividad") {
                    VStack(alignment: .leading, spacing: 0) {
                        if st.events.isEmpty { Text("Sin actividad todavía.").foregroundStyle(.secondary).padding(8) }
                        ForEach(st.events) { e in
                            HStack(spacing: 8) {
                                Image(systemName: e.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(e.ok ? Color.green : .orange)
                                Text(e.text).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(e.date, style: .time).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 3).padding(.horizontal, 8)
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private func chooseFolder() {
        guard let url = ScopedFolder.choose(message: String(localized: "Elige la carpeta que quieres vigilar")),
              let data = ScopedFolder.bookmark(for: url) else { return }
        var j = binding.wrappedValue
        j.localBookmark = data
        j.localName = url.path
        binding.wrappedValue = j
    }
}
