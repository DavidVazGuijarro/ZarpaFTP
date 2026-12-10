import Foundation
import SwiftUI

// MARK: - Proveedores de archivos (local y remoto con la misma interfaz)

protocol FileProvider: Sendable {
    func list(_ path: String) async throws -> [FileItem]
    func makeDirectory(_ path: String) async throws
    func delete(_ items: [FileItem]) async throws
    func rename(_ item: FileItem, to newName: String) async throws
}

struct LocalProvider: FileProvider {
    func list(_ path: String) async throws -> [FileItem] {
        try await Task.detached(priority: .userInitiated) { try LocalFS.list(path) }.value
    }

    func makeDirectory(_ path: String) async throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
    }

    /// Mueve a la Papelera (recuperable), como haría Finder.
    func delete(_ items: [FileItem]) async throws {
        for item in items {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
        }
    }

    func rename(_ item: FileItem, to newName: String) async throws {
        let src = URL(fileURLWithPath: item.path)
        let dst = src.deletingLastPathComponent().appendingPathComponent(newName)
        try FileManager.default.moveItem(at: src, to: dst)
    }
}

struct RemoteProvider: FileProvider {
    let client: RemoteClient

    func list(_ path: String) async throws -> [FileItem] { try await client.list(path) }
    func makeDirectory(_ path: String) async throws { try await client.makeDirectory(path) }

    func delete(_ items: [FileItem]) async throws {
        for item in items {
            if item.isDirectory && !item.isSymlink {
                try await deleteTree(item.path)
            } else {
                try await client.deleteFile(item.path)
            }
        }
    }

    private func deleteTree(_ dir: String) async throws {
        for child in try await client.list(dir) {
            if child.isDirectory && !child.isSymlink {
                try await deleteTree(child.path)
            } else {
                try await client.deleteFile(child.path)
            }
        }
        try await client.deleteDirectory(dir)
    }

    func rename(_ item: FileItem, to newName: String) async throws {
        try await client.rename(item.path, to: RPath.join(RPath.parent(item.path), newName))
    }
}

// MARK: - Modelo de un panel

@MainActor
final class BrowserModel: ObservableObject {
    enum Side { case local, remote }

    let side: Side
    var provider: FileProvider?

    @Published private(set) var path: String
    @Published private(set) var items: [FileItem] = []
    @Published var selection: Set<FileItem.ID> = []
    @Published var sortOrder: [KeyPathComparator<FileItem>] = [KeyPathComparator(\.name, comparator: .localizedStandard)]
    @Published var filter = ""
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var accessDenied = false
    @Published private(set) var backStack: [String] = []
    @Published private(set) var forwardStack: [String] = []

    private var loadTask: Task<Void, Never>?
    private var hasLoaded = false
    /// Carpeta a la que volver si la que se pide ya no existe (solo para la primera carga al restaurar la sesión).
    var fallbackPath: String?

    init(side: Side, startPath: String) {
        self.side = side
        self.path = startPath
    }

    // MARK: Datos visibles

    func visibleItems(showHidden: Bool) -> [FileItem] {
        var list = items
        if !showHidden { list = list.filter { !$0.isHidden } }
        if !filter.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(filter) } }
        list.sort(using: sortOrder)
        // Carpetas primero, conservando el orden elegido
        return list.filter(\.isDirectory) + list.filter { !$0.isDirectory }
    }

    func selectedItems() -> [FileItem] {
        items.filter { selection.contains($0.id) }
    }

    // MARK: Navegación

    func navigate(to newPath: String, recordHistory: Bool = true, keepSelection: Bool = false) {
        guard let provider else { return }
        let previous = path
        loadTask?.cancel()
        isLoading = true
        errorMessage = nil
        loadTask = Task { [weak self] in
            do {
                let list = try await provider.list(newPath)
                guard let self, !Task.isCancelled else { return }
                if recordHistory && self.hasLoaded && newPath != previous {
                    self.backStack.append(previous)
                    self.forwardStack = []
                }
                self.path = newPath
                self.items = list
                if keepSelection {
                    let ids = Set(list.map(\.id))
                    self.selection = self.selection.intersection(ids)
                } else {
                    self.selection = []
                }
                self.accessDenied = false
                self.fallbackPath = nil
                self.hasLoaded = true
                self.isLoading = false
            } catch {
                guard let self, !Task.isCancelled else { return }
                let ns = error as NSError
                let denied = ns.domain == NSCocoaErrorDomain && (ns.code == NSFileReadNoPermissionError || ns.code == 257)
                self.accessDenied = self.side == .local && denied
                if self.accessDenied {
                    self.path = newPath
                    self.items = []
                }
                if !self.accessDenied, let fallback = self.fallbackPath, fallback != newPath {
                    self.fallbackPath = nil
                    self.isLoading = false
                    self.navigate(to: fallback)
                    return
                }
                self.errorMessage = ZarpaFTPError.describe(error)
                self.isLoading = false
            }
        }
    }

    func reload() { navigate(to: path, recordHistory: false, keepSelection: true) }

    func goUp() {
        let parent = side == .local
            ? URL(fileURLWithPath: path).deletingLastPathComponent().path
            : RPath.parent(path)
        if parent != path { navigate(to: parent) }
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(path)
        navigate(to: previous, recordHistory: false)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(path)
        navigate(to: next, recordHistory: false)
    }

    func open(_ item: FileItem) {
        if item.isDirectory || item.isSymlink {
            navigate(to: item.path)
        }
    }

    func reset() {
        loadTask?.cancel()
        items = []
        selection = []
        backStack = []
        forwardStack = []
        hasLoaded = false
        errorMessage = nil
        isLoading = false
    }

    // MARK: Operaciones

    func makeFolder(named name: String) {
        guard let provider, !name.isEmpty else { return }
        let target = side == .local ? (path as NSString).appendingPathComponent(name) : RPath.join(path, name)
        run { try await provider.makeDirectory(target) }
    }

    func rename(_ item: FileItem, to newName: String) {
        guard let provider, !newName.isEmpty, newName != item.name else { return }
        run { try await provider.rename(item, to: newName) }
    }

    func delete(_ toDelete: [FileItem]) {
        guard let provider, !toDelete.isEmpty else { return }
        run { try await provider.delete(toDelete) }
    }

    private func run(_ operation: @escaping () async throws -> Void) {
        Task { [weak self] in
            var failure: String?
            do {
                try await operation()
            } catch {
                failure = ZarpaFTPError.describe(error)
            }
            self?.reload()
            if let failure { self?.errorMessage = failure }
        }
    }
}
