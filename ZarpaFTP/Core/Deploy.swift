import Foundation

struct DeployJob: Identifiable, Codable, Hashable {
    var id = UUID()
    var name = ""
    var siteID: UUID?
    var localBookmark: Data?
    var localName = ""
    var remotePath = "/"
    var excludes = ".git\nnode_modules\n.DS_Store\n*.swp\n*~\n.idea"
    var commands = ""            // uno por línea, se ejecutan en la carpeta del servidor
    var displayName: String { name.isEmpty ? String(localized: "Despliegue sin nombre") : name }
}

struct DeployChange: Identifiable {
    enum Kind { case new, changed }
    let id = UUID()
    let path: String
    let kind: Kind
    let size: Int64
}

private struct UndoManifest: Codable {
    var date: Date
    var remotePath: String
    var changed: [String]
    var created: [String]
}

@MainActor
final class DeployManager: ObservableObject {
    static let shared = DeployManager()

    @Published var jobs: [DeployJob] = [] { didSet { save() } }
    @Published private(set) var plans: [UUID: [DeployChange]] = [:]
    @Published private(set) var logs: [UUID: [String]] = [:]
    @Published private(set) var busy: Set<UUID> = []
    @Published private(set) var undoDates: [UUID: Date] = [:]

    private let dir: URL
    private var fileURL: URL { dir.appendingPathComponent("deploy-jobs.json") }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("ZarpaFTP", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: fileURL) { jobs = (try? JSONDecoder().decode([DeployJob].self, from: d)) ?? [] }
        for j in jobs { if let m = manifest(j.id) { undoDates[j.id] = m.date } }
    }

    private func save() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(jobs) { try? d.write(to: fileURL, options: .atomic) }
    }

    func site(for job: DeployJob) -> Site? { SiteStore.shared.sites.first { $0.id == job.siteID } }
    private func undoDir(_ id: UUID) -> URL { dir.appendingPathComponent("deploy-undo/\(id.uuidString)", isDirectory: true) }
    private func manifest(_ id: UUID) -> UndoManifest? {
        guard let d = try? Data(contentsOf: undoDir(id).appendingPathComponent("manifest.json")) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(UndoManifest.self, from: d)
    }

    private func log(_ id: UUID, _ text: String) { logs[id, default: []].append(text) }

    func remove(_ job: DeployJob) {
        jobs.removeAll { $0.id == job.id }
        plans[job.id] = nil; logs[job.id] = nil; undoDates[job.id] = nil
        try? FileManager.default.removeItem(at: undoDir(job.id))
    }

    // MARK: Vista previa

    func preview(_ job: DeployJob) {
        guard !busy.contains(job.id) else { return }
        guard let site = site(for: job) else { log(job.id, String(localized: "Elige un sitio para este despliegue.")); return }
        guard let root = ScopedFolder.open(job.localBookmark) else { log(job.id, String(localized: "Elige la carpeta local.")); return }
        busy.insert(job.id); logs[job.id] = [String(localized: "Comparando con el servidor…")]
        let patterns = patterns(job)
        Task {
            defer { root.stopAccessingSecurityScopedResource() }
            do {
                let local = WatchEngine.scan(root, patterns: patterns)
                let client = try await HeadlessConnector.connect(site)
                let remote = await Self.remoteTree(client, root: RPath.normalize(job.remotePath))
                await client.disconnect()
                var out: [DeployChange] = []
                for (rel, sig) in local.sorted(by: { $0.key < $1.key }) {
                    if let r = remote[rel] {
                        let newer = (r.modified.map { Date(timeIntervalSince1970: sig.mtime).timeIntervalSince($0) > 2 }) ?? false
                        if r.size != sig.size || newer { out.append(DeployChange(path: rel, kind: .changed, size: sig.size)) }
                    } else {
                        out.append(DeployChange(path: rel, kind: .new, size: sig.size))
                    }
                }
                plans[job.id] = out
                logs[job.id] = [out.isEmpty ? String(localized: "No hay cambios que desplegar.") : String(localized: "\(out.count) archivos para subir.")]
            } catch {
                logs[job.id] = [ZarpaFTPError.describe(error)]
            }
            busy.remove(job.id)
        }
    }

    private static func remoteTree(_ client: RemoteClient, root: String) async -> [String: FileItem] {
        var out: [String: FileItem] = [:]
        var queue = [root]; var visited = 0
        let base = root == "/" ? 1 : root.count + 1
        while let dir = queue.popLast(), visited < 30_000 {
            guard let items = try? await client.list(dir) else { continue }
            for item in items where item.name != "." && item.name != ".." {
                visited += 1
                if item.isDirectory { if !item.isSymlink { queue.append(item.path) } }
                else if item.path.count >= base { out[String(item.path.dropFirst(base))] = item }
            }
        }
        return out
    }

    private func patterns(_ job: DeployJob) -> [String] {
        job.excludes.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    // MARK: Desplegar

    func deploy(_ job: DeployJob) {
        guard !busy.contains(job.id), let plan = plans[job.id], !plan.isEmpty else { return }
        guard let site = site(for: job), let root = ScopedFolder.open(job.localBookmark) else { return }
        busy.insert(job.id); logs[job.id] = []
        let undo = undoDir(job.id)
        try? FileManager.default.removeItem(at: undo)
        try? FileManager.default.createDirectory(at: undo.appendingPathComponent("files"), withIntermediateDirectories: true)
        let remoteRoot = RPath.normalize(job.remotePath)
        let commands = job.commands.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        Task {
            defer { root.stopAccessingSecurityScopedResource() }
            var changed: [String] = [], created: [String] = []
            do {
                let client = try await HeadlessConnector.connect(site)
                var made: Set<String> = []
                log(job.id, String(localized: "Guardando copia de lo que se va a reemplazar…"))
                for c in plan where c.kind == .changed {
                    let dest = undo.appendingPathComponent("files/" + c.path)
                    try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try await client.download(remote: RPath.join(remoteRoot, c.path), to: dest, offset: 0, progress: { _ in }, isCancelled: { false })
                    changed.append(c.path)
                }
                for c in plan where c.kind == .new { created.append(c.path) }
                writeManifest(job.id, UndoManifest(date: Date(), remotePath: remoteRoot, changed: changed, created: created))
                log(job.id, String(localized: "Subiendo archivos…"))
                for c in plan {
                    var acc = remoteRoot
                    for part in c.path.split(separator: "/").dropLast() {
                        acc = RPath.join(acc, String(part))
                        if !made.contains(acc) { try? await client.makeDirectory(acc); made.insert(acc) }
                    }
                    try await client.upload(local: root.appendingPathComponent(c.path), to: RPath.join(remoteRoot, c.path), offset: 0, progress: { _ in }, isCancelled: { false })
                }
                log(job.id, String(localized: "\(plan.count) archivos subidos."))
                if !commands.isEmpty {
                    if let sftp = client as? SFTPRemoteClient {
                        for cmd in commands {
                            log(job.id, "$ " + cmd)
                            let out = try await sftp.runCommandText("cd \(BackupEngine.shellQuote(remoteRoot)) && (\(cmd)) 2>&1; echo \"[exit $?]\"")
                            log(job.id, out.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    } else {
                        log(job.id, String(localized: "Los comandos solo se pueden ejecutar con SFTP (SSH)."))
                    }
                }
                await client.disconnect()
                plans[job.id] = []
                undoDates[job.id] = manifest(job.id)?.date
                log(job.id, String(localized: "Despliegue terminado."))
                Notifier.post(title: String(localized: "Despliegue terminado"), body: job.displayName, id: "deploy-\(job.id)")
            } catch {
                log(job.id, ZarpaFTPError.describe(error))
                if changed.isEmpty && created.isEmpty { try? FileManager.default.removeItem(at: undo) }
                else { undoDates[job.id] = manifest(job.id)?.date }
            }
            busy.remove(job.id)
        }
    }

    private func writeManifest(_ id: UUID, _ m: UndoManifest) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(m) { try? d.write(to: undoDir(id).appendingPathComponent("manifest.json")) }
    }

    // MARK: Deshacer

    func undo(_ job: DeployJob) {
        guard !busy.contains(job.id), let m = manifest(job.id), let site = site(for: job) else { return }
        busy.insert(job.id); logs[job.id] = [String(localized: "Deshaciendo el último despliegue…")]
        let undo = undoDir(job.id)
        Task {
            do {
                let client = try await HeadlessConnector.connect(site)
                for rel in m.changed {
                    try await client.upload(local: undo.appendingPathComponent("files/" + rel), to: RPath.join(m.remotePath, rel), offset: 0, progress: { _ in }, isCancelled: { false })
                }
                for rel in m.created { try? await client.deleteFile(RPath.join(m.remotePath, rel)) }
                await client.disconnect()
                try? FileManager.default.removeItem(at: undo)
                undoDates[job.id] = nil
                log(job.id, String(localized: "Despliegue deshecho: \(m.changed.count) restaurados, \(m.created.count) eliminados."))
            } catch {
                log(job.id, ZarpaFTPError.describe(error))
            }
            busy.remove(job.id)
        }
    }
}
