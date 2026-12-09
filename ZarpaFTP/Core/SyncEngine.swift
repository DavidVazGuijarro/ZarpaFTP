import Foundation

enum SyncMode: String, CaseIterable, Identifiable {
    case toRemote, toLocal, both
    var id: String { rawValue }
}

enum SyncAction: Equatable {
    case upload, download, deleteRemote, deleteLocal

    var symbol: String {
        switch self {
        case .upload: return "arrow.up.circle"
        case .download: return "arrow.down.circle"
        case .deleteRemote, .deleteLocal: return "trash"
        }
    }
}

struct SyncEntry: Identifiable, Hashable {
    var id: String { rel }
    let rel: String                 // ruta relativa, con "/"
    let action: SyncAction
    let isDirectory: Bool
    let localSize: Int64?
    let remoteSize: Int64?
    let reason: String
    var selected = true
}

enum SyncEngine {
    /// Archivos que nunca se sincronizan.
    static func isIgnored(_ name: String) -> Bool {
        name == ".DS_Store" || name == ".localized" || name.hasPrefix("._") || name == "Thumbs.db"
    }

    static func scanLocal(root: URL) -> [String: FileItem] {
        var result: [String: FileItem] = [:]
        func walk(_ dir: String, rel: String) {
            guard let items = try? LocalFS.list(dir) else { return }
            for item in items where !isIgnored(item.name) {
                let r = rel.isEmpty ? item.name : rel + "/" + item.name
                result[r] = item
                if item.isDirectory && !item.isSymlink { walk(item.path, rel: r) }
            }
        }
        walk(root.path, rel: "")
        return result
    }

    static func scanRemote(root: String, client: RemoteClient, onProgress: @escaping (Int) -> Void) async throws -> [String: FileItem] {
        var result: [String: FileItem] = [:]
        func walk(_ dir: String, rel: String) async throws {
            try Task.checkCancellation()
            let items = try await client.list(dir)
            for item in items where !isIgnored(item.name) && item.name != "." && item.name != ".." {
                let r = rel.isEmpty ? item.name : rel + "/" + item.name
                result[r] = item
                if item.isDirectory && !item.isSymlink { try await walk(item.path, rel: r) }
            }
            onProgress(result.count)
        }
        try await walk(root, rel: "")
        return result
    }

    /// Compara los dos lados y decide qué hacer con cada elemento.
    static func plan(local: [String: FileItem], remote: [String: FileItem],
                     mode: SyncMode, deleteExtras: Bool, sizeOnly: Bool) -> [SyncEntry] {
        var entries: [SyncEntry] = []
        let keys = Set(local.keys).union(remote.keys).sorted()

        func differs(_ l: FileItem, _ r: FileItem) -> (differs: Bool, localNewer: Bool) {
            if l.size != r.size { return (true, (l.modified ?? .distantPast) > (r.modified ?? .distantPast)) }
            if sizeOnly { return (false, false) }
            guard let lm = l.modified, let rm = r.modified else { return (false, false) }
            let delta = lm.timeIntervalSince(rm)
            // Tolerancia: muchos servidores FTP solo dan la fecha al minuto
            return (abs(delta) > 120, delta > 0)
        }

        for rel in keys {
            let l = local[rel], r = remote[rel]
            switch (l, r) {
            case let (l?, nil):
                switch mode {
                case .toRemote, .both:
                    entries.append(SyncEntry(rel: rel, action: .upload, isDirectory: l.isDirectory,
                                             localSize: l.size, remoteSize: nil,
                                             reason: String(localized: "Solo existe en el Mac")))
                case .toLocal:
                    if deleteExtras {
                        entries.append(SyncEntry(rel: rel, action: .deleteLocal, isDirectory: l.isDirectory,
                                                 localSize: l.size, remoteSize: nil,
                                                 reason: String(localized: "No existe en el servidor")))
                    }
                }
            case let (nil, r?):
                switch mode {
                case .toLocal, .both:
                    entries.append(SyncEntry(rel: rel, action: .download, isDirectory: r.isDirectory,
                                             localSize: nil, remoteSize: r.size,
                                             reason: String(localized: "Solo existe en el servidor")))
                case .toRemote:
                    if deleteExtras {
                        entries.append(SyncEntry(rel: rel, action: .deleteRemote, isDirectory: r.isDirectory,
                                                 localSize: nil, remoteSize: r.size,
                                                 reason: String(localized: "No existe en el Mac")))
                    }
                }
            case let (l?, r?):
                if l.isDirectory || r.isDirectory { continue }       // las carpetas existentes no hacen falta
                let d = differs(l, r)
                guard d.differs else { continue }
                switch mode {
                case .toRemote:
                    entries.append(SyncEntry(rel: rel, action: .upload, isDirectory: false, localSize: l.size, remoteSize: r.size,
                                             reason: String(localized: "Distinto en el servidor")))
                case .toLocal:
                    entries.append(SyncEntry(rel: rel, action: .download, isDirectory: false, localSize: l.size, remoteSize: r.size,
                                             reason: String(localized: "Distinto en el Mac")))
                case .both:
                    if d.localNewer {
                        entries.append(SyncEntry(rel: rel, action: .upload, isDirectory: false, localSize: l.size, remoteSize: r.size,
                                                 reason: String(localized: "Más reciente en el Mac")))
                    } else {
                        entries.append(SyncEntry(rel: rel, action: .download, isDirectory: false, localSize: l.size, remoteSize: r.size,
                                                 reason: String(localized: "Más reciente en el servidor")))
                    }
                }
            case (nil, nil):
                break
            }
        }
        return entries
    }
}

@MainActor
final class SyncModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case scanning(Int)
        case ready
        case applying
        case done(String)
        case failed(String)
    }

    let localRoot: URL
    let remoteRoot: String

    @Published var mode: SyncMode = .toRemote
    @Published var deleteExtras = false
    @Published var sizeOnly = false
    @Published private(set) var phase: Phase = .idle
    @Published var entries: [SyncEntry] = []

    private var localTree: [String: FileItem] = [:]
    private var remoteTree: [String: FileItem] = [:]
    private var scanTask: Task<Void, Never>?

    init(localRoot: URL, remoteRoot: String) {
        self.localRoot = localRoot
        self.remoteRoot = remoteRoot
    }

    var selectedEntries: [SyncEntry] { entries.filter(\.selected) }
    var hasSelectedDeletions: Bool { selectedEntries.contains { $0.action == .deleteLocal || $0.action == .deleteRemote } }

    func compare(makeClient: (() -> RemoteClient)?) {
        guard let makeClient else { phase = .failed(String(localized: "No hay conexión con el servidor.")); return }
        scanTask?.cancel()
        phase = .scanning(0)
        entries = []
        let root = localRoot, remotePath = remoteRoot
        scanTask = Task { [weak self] in
            let client = makeClient()
            do {
                let local = await Task.detached(priority: .userInitiated) { SyncEngine.scanLocal(root: root) }.value
                _ = try await client.connect()
                let remote = try await SyncEngine.scanRemote(root: remotePath, client: client) { count in
                    Task { @MainActor in
                        if let self, case .scanning = self.phase { self.phase = .scanning(count) }
                    }
                }
                await client.disconnect()
                guard let self, !Task.isCancelled else { return }
                self.localTree = local
                self.remoteTree = remote
                self.recompute()
                self.phase = .ready
            } catch {
                await client.disconnect()
                if Task.isCancelled { return }
                self?.phase = .failed(ZarpaFTPError.describe(error))
            }
        }
    }

    /// Vuelve a calcular el plan con los datos ya leídos (al cambiar las opciones).
    func recompute() {
        guard !localTree.isEmpty || !remoteTree.isEmpty || phase == .ready else { return }
        entries = SyncEngine.plan(local: localTree, remote: remoteTree, mode: mode,
                                  deleteExtras: deleteExtras, sizeOnly: sizeOnly)
    }

    func cancel() { scanTask?.cancel() }

    func setAll(_ selected: Bool) {
        for i in entries.indices { entries[i].selected = selected }
    }

    /// Ejecuta el plan: borrados inmediatos y transferencias a la cola.
    func apply(session: ConnectionSession) async {
        guard let client = session.currentClient else { phase = .failed(String(localized: "No hay conexión con el servidor.")); return }
        phase = .applying
        let chosen = selectedEntries
        var errors: [String] = []

        // Borrados (primero archivos, luego carpetas de dentro hacia fuera)
        let remoteDeletes = chosen.filter { $0.action == .deleteRemote }
        for e in remoteDeletes.sorted(by: { ($0.isDirectory ? 1 : 0, -$0.rel.count) < ($1.isDirectory ? 1 : 0, -$1.rel.count) }) {
            let path = RPath.join(remoteRoot, e.rel)
            do {
                if e.isDirectory { try await client.deleteDirectory(path) } else { try await client.deleteFile(path) }
            } catch {
                errors.append("\(e.rel): \(ZarpaFTPError.describe(error))")
            }
        }
        let localDeletes = chosen.filter { $0.action == .deleteLocal }
        for e in localDeletes.sorted(by: { $0.rel.count > $1.rel.count }) {
            let url = localRoot.appendingPathComponent(e.rel)
            if FileManager.default.fileExists(atPath: url.path) {
                do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                catch { errors.append("\(e.rel): \(error.localizedDescription)") }
            }
        }

        // Transferencias
        var uploads: [(local: URL, remote: String, size: Int64)] = []
        var downloads: [(remote: String, local: URL, size: Int64, modified: Date?)] = []
        var dirs = Set<String>()
        var localDirsOnly: [String] = []
        for e in chosen {
            switch e.action {
            case .upload:
                if e.isDirectory {
                    dirs.insert(RPath.join(remoteRoot, e.rel))
                } else {
                    uploads.append((localRoot.appendingPathComponent(e.rel), RPath.join(remoteRoot, e.rel), e.localSize ?? 0))
                    var parent = (e.rel as NSString).deletingLastPathComponent
                    while !parent.isEmpty && remoteTree[parent] == nil {
                        dirs.insert(RPath.join(remoteRoot, parent))
                        parent = (parent as NSString).deletingLastPathComponent
                    }
                }
            case .download:
                if e.isDirectory {
                    localDirsOnly.append(e.rel)
                } else {
                    let item = remoteTree[e.rel]
                    downloads.append((RPath.join(remoteRoot, e.rel), localRoot.appendingPathComponent(e.rel),
                                      e.remoteSize ?? 0, item?.modified))
                }
            default: break
            }
        }
        for rel in localDirsOnly {
            try? FileManager.default.createDirectory(at: localRoot.appendingPathComponent(rel), withIntermediateDirectories: true)
        }
        await session.queue.enqueueSync(uploads: uploads, downloads: downloads, remoteDirs: Array(dirs), using: client)

        if errors.isEmpty {
            phase = .done(String(localized: "Sincronización en marcha: \(uploads.count + downloads.count) archivos en la cola de transferencias."))
        } else {
            phase = .failed(errors.prefix(5).joined(separator: "\n"))
        }
        session.local.reload()
        session.remote.reload()
    }
}
