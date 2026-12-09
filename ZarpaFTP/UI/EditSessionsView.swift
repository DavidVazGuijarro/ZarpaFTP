import SwiftUI

/// Lista de archivos del servidor que se están editando en local.
struct EditSessionsView: View {
    @ObservedObject var editor: RemoteEditor

    var body: some View {
        VStack(spacing: 0) {
            ForEach(editor.sessions) { session in
                EditSessionRow(session: session, editor: editor)
                Divider()
            }
        }
    }
}

private struct EditSessionRow: View {
    @ObservedObject var session: RemoteEditSession
    let editor: RemoteEditor
    @State private var showDiff = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.pencil").foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.name).lineLimit(1).truncationMode(.middle)
                Text(session.remotePath).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.head)
            }
            Spacer()
            statusView
            if session.state == .conflict {
                Button("Ver diferencias") { showDiff = true }.buttonStyle(.borderless)
                Button("Sobrescribir") { Task { await editor.overwriteRemote(session) } }
                    .buttonStyle(.borderless).foregroundStyle(.orange)
                    .help("Sube tu versión y reemplaza la del servidor")
                Button("Usar la del servidor") { Task { await editor.useRemoteVersion(session) } }
                    .buttonStyle(.borderless)
                    .help("Descarta tus cambios y recupera la versión del servidor")
            }
            Button("Terminar") { Task { await editor.finish(session) } }
                .buttonStyle(.borderless)
                .help("Sube los últimos cambios y borra la copia local")
            if case .failed = session.state {
                Button("Descartar") { editor.discard(session) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.accentColor.opacity(0.07))
        .sheet(isPresented: $showDiff) { DiffSheet(session: session, editor: editor) { showDiff = false } }
    }

    @ViewBuilder
    private var statusView: some View {
        switch session.state {
        case .downloading:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Descargando…") }
                .font(.caption).foregroundStyle(.secondary)
        case .editing:
            Text("Editando: se subirá al guardar").font(.caption).foregroundStyle(.secondary)
        case .uploading:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Subiendo cambios…") }
                .font(.caption).foregroundStyle(.secondary)
        case .synced:
            Label("Sincronizado", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        case .conflict:
            Label("Conflicto: el servidor cambió", systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange).lineLimit(1)
        }
    }
}

// MARK: - Diferencias

private struct DiffSheet: View {
    let session: RemoteEditSession
    let editor: RemoteEditor
    let close: () -> Void
    @State private var lines: [DiffLine]?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Diferencias en \(session.name)").font(.headline)
            HStack(spacing: 14) {
                Label("Solo en el servidor", systemImage: "minus.square.fill").foregroundStyle(.red)
                Label("Solo en tu copia", systemImage: "plus.square.fill").foregroundStyle(.green)
            }
            .font(.caption)
            Group {
                if let error {
                    Text(error).foregroundStyle(.red)
                } else if let lines {
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(lines) { l in
                                Text(prefix(l.kind) + l.text)
                                    .font(.system(.callout, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 6)
                                    .background(color(l.kind))
                            }
                        }
                    }
                } else {
                    ProgressView("Descargando la versión del servidor…")
                }
            }
            .frame(minWidth: 700, minHeight: 380)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            HStack { Spacer(); Button("Cerrar") { close() } }
        }
        .padding(18)
        .task {
            do { lines = try await editor.diff(session) } catch { self.error = ZarpaFTPError.describe(error) }
        }
    }

    private func prefix(_ k: DiffLine.Kind) -> String { k == .added ? "+ " : (k == .removed ? "- " : "  ") }
    private func color(_ k: DiffLine.Kind) -> Color {
        switch k { case .added: return .green.opacity(0.18); case .removed: return .red.opacity(0.18); case .same: return .clear }
    }
}
