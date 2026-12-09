import Foundation

/// Marcador de ruta: una carpeta favorita, del Mac o de un servidor concreto.
struct PathBookmark: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var path: String
    /// "local" o la clave del servidor (usuario@host)
    var scope: String
}

@MainActor
final class BookmarkStore: ObservableObject {
    static let shared = BookmarkStore()
    static let localScope = "local"

    @Published private(set) var all: [PathBookmark] = []
    private let key = "pathBookmarks"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([PathBookmark].self, from: data) {
            all = list
        }
    }

    func list(scope: String) -> [PathBookmark] {
        all.filter { $0.scope == scope }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func contains(path: String, scope: String) -> Bool {
        all.contains { $0.scope == scope && $0.path == path }
    }

    func add(path: String, scope: String, name: String? = nil) {
        guard !contains(path: path, scope: scope) else { return }
        let fallback = path == "/" ? "/" : (path as NSString).lastPathComponent
        all.append(PathBookmark(name: name ?? fallback, path: path, scope: scope))
        save()
    }

    func remove(path: String, scope: String) {
        all.removeAll { $0.scope == scope && $0.path == path }
        save()
    }

    func remove(_ bookmark: PathBookmark) {
        all.removeAll { $0.id == bookmark.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: key) }
    }
}

extension Site {
    /// Identifica "el mismo servidor" aunque se conecte de distintas formas (guardado o conexión rápida).
    var bookmarkKey: String { "\(username.lowercased())@\(host.lowercased())" }
}
