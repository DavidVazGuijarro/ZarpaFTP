import SwiftUI

/// Menú de marcadores de ruta (carpetas favoritas) de un panel.
struct BookmarksMenu: View {
    @ObservedObject private var store = BookmarkStore.shared
    let scope: String
    let currentPath: String
    let isEnabled: Bool
    let go: (String) -> Void

    private var isBookmarked: Bool { store.contains(path: currentPath, scope: scope) }

    var body: some View {
        Menu {
            if isBookmarked {
                Button("Quitar esta carpeta de marcadores", systemImage: "star.slash") {
                    store.remove(path: currentPath, scope: scope)
                }
            } else {
                Button("Añadir esta carpeta a marcadores", systemImage: "star") {
                    store.add(path: currentPath, scope: scope)
                }
            }
            let list = store.list(scope: scope)
            if !list.isEmpty {
                Divider()
                ForEach(list) { bookmark in
                    Button(bookmark.name) { go(bookmark.path) }
                        .help(bookmark.path)
                }
                Divider()
                Menu("Quitar marcador") {
                    ForEach(list) { bookmark in
                        Button(bookmark.name) { store.remove(bookmark) }
                    }
                }
            }
        } label: {
            Image(systemName: isBookmarked ? "star.fill" : "star")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(!isEnabled)
        .help("Marcadores")
    }
}
