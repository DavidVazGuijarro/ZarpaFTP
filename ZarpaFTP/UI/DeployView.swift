import SwiftUI

struct DeployView: View {
    @ObservedObject private var manager = DeployManager.shared
    @EnvironmentObject private var settings: AppSettings
    @State private var selection: UUID?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(manager.jobs) { job in
                    Label(job.displayName, systemImage: "paperplane").tag(job.id)
                        .contextMenu {
                            Button("Eliminar", role: .destructive) {
                                if selection == job.id { selection = nil }
                                manager.remove(job)
                            }
                        }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
            .overlay {
                if manager.jobs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "paperplane").font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("Aún no tienes despliegues").font(.headline)
                        Text("Crea uno con el botón +").foregroundStyle(.secondary).font(.callout)
                    }
                }
            }
            .toolbar {
                ToolbarItem {
                    Button {
                        var j = DeployJob()
                        j.name = String(localized: "Nuevo despliegue")
                        j.siteID = SiteStore.shared.sites.first?.id
                        manager.jobs.append(j); selection = j.id
                    } label: { Label("Nuevo despliegue", systemImage: "plus") }
                    .help("Nuevo despliegue")
                }
            }
        } detail: {
            if let id = selection, manager.jobs.contains(where: { $0.id == id }) {
                DeployDetail(jobID: id).id(id)
            } else {
                Text("Elige un despliegue o crea uno nuevo").foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 860, minHeight: 580)
        .tint(settings.theme.color)
    }
}

private struct DeployDetail: View {
    let jobID: UUID
    @ObservedObject private var manager = DeployManager.shared
    @ObservedObject private var sites = SiteStore.shared

    private var binding: Binding<DeployJob> {
        Binding(get: { manager.jobs.first { $0.id == jobID } ?? DeployJob() },
                set: { new in if let i = manager.jobs.firstIndex(where: { $0.id == jobID }) { manager.jobs[i] = new } })
    }

    var body: some View {
        let b = binding
        let job = b.wrappedValue
        let plan = manager.plans[jobID] ?? []
        let busy = manager.busy.contains(jobID)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GroupBox("Origen y destino") {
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
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Excluir (uno por línea)").font(.caption).foregroundStyle(.secondary)
                            TextEditor(text: b.excludes).font(.system(.callout, design: .monospaced)).frame(height: 60)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Comandos tras subir (uno por línea, solo SFTP)").font(.caption).foregroundStyle(.secondary)
                            TextEditor(text: b.commands).font(.system(.callout, design: .monospaced)).frame(height: 60)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                            Text("Se ejecutan en la carpeta del servidor, por ejemplo: composer install --no-dev").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Button { manager.preview(job) } label: { Label("Ver cambios", systemImage: "list.bullet.rectangle") }
                            Button { manager.deploy(job) } label: { Label("Desplegar", systemImage: "paperplane.fill") }
                                .buttonStyle(.borderedProminent).disabled(plan.isEmpty)
                            if let date = manager.undoDates[jobID] {
                                Button { manager.undo(job) } label: { Label("Deshacer el último", systemImage: "arrow.uturn.backward") }
                                    .help(String(localized: "Despliegue del \(date.formatted(date: .abbreviated, time: .shortened))"))
                            }
                            if busy { ProgressView().controlSize(.small) }
                            Spacer()
                        }
                        Text("Antes de subir, se guarda una copia de los archivos que se van a reemplazar para poder deshacerlo.")
                            .font(.caption).foregroundStyle(.secondary)
                        if !plan.isEmpty {
                            Divider()
                            ForEach(plan.prefix(300)) { c in
                                HStack(spacing: 8) {
                                    Image(systemName: c.kind == .new ? "plus.circle.fill" : "pencil.circle.fill")
                                        .foregroundStyle(c.kind == .new ? Color.green : .orange)
                                    Text(c.path).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(c.kind == .new ? String(localized: "Nuevo") : String(localized: "Modificado"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if plan.count > 300 { Text(String(localized: "…y \(plan.count - 300) más")).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .padding(8)
                }
                if let lines = manager.logs[jobID], !lines.isEmpty {
                    GroupBox("Registro") {
                        Text(lines.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled).padding(8)
                    }
                }
            }
            .padding(20)
        }
    }

    private func chooseFolder() {
        guard let url = ScopedFolder.choose(message: String(localized: "Elige la carpeta que quieres desplegar")),
              let data = ScopedFolder.bookmark(for: url) else { return }
        var j = binding.wrappedValue
        j.localBookmark = data; j.localName = url.path
        binding.wrappedValue = j
    }
}
