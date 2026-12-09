import SwiftUI

struct SyncView: View {
    @ObservedObject var session: ConnectionSession
    @StateObject private var model: SyncModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDeletions = false

    init(session: ConnectionSession) {
        self.session = session
        _model = StateObject(wrappedValue: SyncModel(localRoot: URL(fileURLWithPath: session.local.path, isDirectory: true),
                                                     remoteRoot: session.remote.path))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sincronizar carpetas").font(.title2.bold())

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Label("Mac", systemImage: "internaldrive").foregroundStyle(.secondary)
                    Text(model.localRoot.path).font(.system(.body, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                }
                GridRow {
                    Label("Servidor", systemImage: "network").foregroundStyle(.secondary)
                    Text(model.remoteRoot).font(.system(.body, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                }
            }

            Picker("Dirección", selection: $model.mode) {
                Text("Mac al servidor").tag(SyncMode.toRemote)
                Text("Servidor al Mac").tag(SyncMode.toLocal)
                Text("En ambos sentidos").tag(SyncMode.both)
            }
            .pickerStyle(.segmented)
            .onChange(of: model.mode) { refresh() }

            VStack(alignment: .leading, spacing: 4) {
                if model.mode != .both {
                    Toggle(model.mode == .toRemote ? String(localized: "Eliminar del servidor lo que no esté en el Mac")
                                                   : String(localized: "Mover a la Papelera lo que no esté en el servidor"),
                           isOn: $model.deleteExtras)
                        .onChange(of: model.deleteExtras) { refresh() }
                }
                Toggle("Comparar solo por tamaño (ignorar fechas)", isOn: $model.sizeOnly)
                    .onChange(of: model.sizeOnly) { refresh() }
            }

            Divider()
            content
            Divider()

            HStack {
                if case .ready = model.phase, !model.entries.isEmpty {
                    Button("Marcar todo") { model.setAll(true) }
                    Button("Desmarcar todo") { model.setAll(false) }
                }
                Spacer()
                Button("Cerrar") { model.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Comparar") { model.compare(makeClient: session.makeClient) }
                    .disabled(isBusy)
                Button("Sincronizar") {
                    if model.hasSelectedDeletions { confirmDeletions = true } else { run() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canApply)
            }
        }
        .padding(20)
        .frame(width: 720, height: 560)
        .confirmationDialog("Hay elementos que se van a eliminar", isPresented: $confirmDeletions, titleVisibility: .visible) {
            Button("Sincronizar y eliminar", role: .destructive) { run() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Lo que se elimine del servidor no se puede recuperar. Lo del Mac irá a la Papelera.")
        }
        .onAppear { model.compare(makeClient: session.makeClient) }
    }

    private var isBusy: Bool {
        switch model.phase {
        case .scanning, .applying: return true
        default: return false
        }
    }

    private var canApply: Bool {
        if case .ready = model.phase { return !model.selectedEntries.isEmpty }
        return false
    }

    private func refresh() {
        if case .ready = model.phase { model.recompute() }
    }

    private func run() {
        Task { await model.apply(session: session) }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            Spacer()
        case .scanning(let count):
            VStack(spacing: 10) {
                ProgressView()
                Text("Comparando… \(count) elementos leídos").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            if model.entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle").font(.system(size: 34)).foregroundStyle(.green)
                    Text("Todo está sincronizado").font(.headline)
                    Text("No hay diferencias entre las dos carpetas.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List($model.entries) { $entry in
                    HStack(spacing: 8) {
                        Toggle("", isOn: $entry.selected).labelsHidden()
                        Image(systemName: entry.action.symbol)
                            .foregroundStyle(entry.action == .deleteLocal || entry.action == .deleteRemote ? Color.red : Color.accentColor)
                            .frame(width: 20)
                        Image(systemName: entry.isDirectory ? "folder" : "doc").foregroundStyle(.secondary)
                        Text(entry.rel).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(entry.reason).font(.caption).foregroundStyle(.secondary)
                        Text(sizeText(entry)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 80, alignment: .trailing)
                    }
                }
                .listStyle(.plain)
                Text("\(model.selectedEntries.count) de \(model.entries.count) elementos seleccionados")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .applying:
            VStack(spacing: 10) {
                ProgressView()
                Text("Preparando la sincronización…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .done(let message):
            VStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle").font(.system(size: 34)).foregroundStyle(Color.accentColor)
                Text(message).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 30)).foregroundStyle(.orange)
                Text(message).multilineTextAlignment(.center).frame(maxWidth: 520)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func sizeText(_ entry: SyncEntry) -> String {
        if entry.isDirectory { return "" }
        switch entry.action {
        case .upload, .deleteLocal: return Format.bytes(entry.localSize ?? 0)
        case .download, .deleteRemote: return Format.bytes(entry.remoteSize ?? 0)
        }
    }
}
