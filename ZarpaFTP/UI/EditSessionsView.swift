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
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange).lineLimit(1)
        }
    }
}
