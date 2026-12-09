import Foundation

@MainActor
final class ServerSearchModel: ObservableObject {
    @Published var query = ""
    @Published var inContents = false
    @Published private(set) var results: [FileItem] = []
    @Published private(set) var isSearching = false
    @Published private(set) var visited = 0
    @Published private(set) var note: String?

    private var task: Task<Void, Never>?
    private let maxVisited = 30_000
    private let maxResults = 500

    func start(root: String, makeClient: (() -> RemoteClient)?) {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, let make = makeClient else { return }
        cancel()
        results = []; visited = 0; note = nil; isSearching = true
        let contents = inContents
        task = Task { [weak self] in
            let client = make()
            do {
                _ = try await client.connect()
                if contents {
                    try await self?.searchContents(client, root: root, text: text)
                } else {
                    try await self?.searchNames(client, root: root, text: text)
                }
            } catch {
                self?.note = ZarpaFTPError.describe(error)
            }
            await client.disconnect()
            self?.isSearching = false
        }
    }

    func cancel() { task?.cancel(); task = nil; isSearching = false }

    private func matches(_ name: String, _ text: String) -> Bool {
        if text.contains("*") || text.contains("?") {
            return fnmatch(text.lowercased(), name.lowercased(), 0) == 0
        }
        return name.localizedCaseInsensitiveContains(text)
    }

    private func searchNames(_ client: RemoteClient, root: String, text: String) async throws {
        var queue = [root]
        while let dir = queue.popLast() {
            if Task.isCancelled { return }
            if visited >= maxVisited { note = String(localized: "Búsqueda limitada: se han revisado demasiados elementos."); return }
            guard let items = try? await client.list(dir) else { continue }
            for item in items where item.name != "." && item.name != ".." {
                visited += 1
                if matches(item.name, text) {
                    results.append(item)
                    if results.count >= maxResults { note = String(localized: "Se muestran los primeros \(maxResults) resultados."); return }
                }
                if item.isDirectory && !item.isSymlink { queue.append(item.path) }
            }
        }
    }

    private func searchContents(_ client: RemoteClient, root: String, text: String) async throws {
        guard let sftp = client as? SFTPRemoteClient else {
            note = String(localized: "Buscar dentro de los archivos solo funciona con SFTP (SSH).")
            return
        }
        let command = "grep -rIlF --exclude-dir=.git --exclude-dir=node_modules -e \(BackupEngine.shellQuote(text)) -- \(BackupEngine.shellQuote(root)) 2>/dev/null | head -\(maxResults)"
        let out = try await sftp.runCommandText(command)
        for line in out.split(whereSeparator: \.isNewline) {
            let path = String(line)
            results.append(FileItem(name: RPath.lastComponent(path), path: path, isDirectory: false))
        }
        if results.isEmpty { note = String(localized: "No se ha encontrado nada.") }
    }
}
