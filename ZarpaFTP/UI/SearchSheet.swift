import SwiftUI

struct SearchSheet: View {
    @ObservedObject var session: ConnectionSession
    @StateObject private var model = ServerSearchModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Buscar en el servidor").font(.headline)
            Text(String(localized: "En \(session.remote.path) y sus subcarpetas")).font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("", text: $model.query, prompt: Text("Nombre (admite * y ?)"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { run() }
                if model.isSearching {
                    Button("Parar") { model.cancel() }
                } else {
                    Button("Buscar") { run() }.keyboardShortcut(.defaultAction)
                }
            }
            Toggle("Buscar dentro de los archivos (solo SFTP)", isOn: $model.inContents)
            HStack(spacing: 8) {
                if model.isSearching { ProgressView().controlSize(.small) }
                Text(String(localized: "\(model.visited) elementos revisados · \(model.results.count) resultados"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let note = model.note { Text(note).font(.caption).foregroundStyle(.orange) }
            List(model.results) { item in
                HStack {
                    Image(systemName: item.isDirectory ? "folder" : "doc").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name)
                        Text(item.path).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                    Spacer()
                    Button("Ir a la carpeta") { go(item) }.buttonStyle(.borderless)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { go(item) }
            }
            .frame(minHeight: 260)
            HStack { Spacer(); Button("Cerrar") { model.cancel(); dismiss() } }
        }
        .padding(18)
        .frame(width: 640, height: 520)
    }

    private func run() { model.start(root: session.remote.path, makeClient: session.makeClient) }

    private func go(_ item: FileItem) {
        model.cancel()
        session.remote.navigate(to: item.isDirectory ? item.path : RPath.parent(item.path))
        dismiss()
    }
}
