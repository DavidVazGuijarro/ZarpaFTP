import Foundation
import Darwin

// MARK: - Modelos

enum BackupSchedule: String, Codable, CaseIterable, Identifiable {
    case manual, hourly, every6h, daily, weekly
    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: return String(localized: "Solo manual")
        case .hourly: return String(localized: "Cada hora")
        case .every6h: return String(localized: "Cada 6 horas")
        case .daily: return String(localized: "Cada día")
        case .weekly: return String(localized: "Cada semana")
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .manual: return nil
        case .hourly: return 3600
        case .every6h: return 6 * 3600
        case .daily: return 24 * 3600
        case .weekly: return 7 * 24 * 3600
        }
    }
}

struct BackupJob: Identifiable, Codable, Hashable {
    var id = UUID()
    var name = ""
    var siteID: UUID?
    var remotePath = "/"
    var destinationBookmark: Data?
    var destinationName = ""
    var schedule: BackupSchedule = .daily
    var keep = 7
    var excludes = ".git\nnode_modules\n.DS_Store\ncache"
    var includeDatabase = false
    var enabled = true
    var lastRun: Date?
    var lastOK: Bool?
    var lastMessage = ""

    var displayName: String { name.isEmpty ? String(localized: "Copia sin nombre") : name }
    var dumpAccount: String { "dbdump-\(id.uuidString)" }
    var restoreAccount: String { "dbrestore-\(id.uuidString)" }

    /// Carpeta del trabajo dentro del destino.
    var folderName: String {
        let safe = displayName.map { "/:\\".contains($0) ? "-" : $0 }
        return String(safe) + "-" + id.uuidString.prefix(6)
    }
}

struct BackupManifest: Codable, Hashable {
    var date: Date
    var remotePath: String
    var fileCount: Int
    var totalBytes: Int64
    var reusedFiles: Int
    var hasDatabase: Bool
    var databaseFile: String?
    var databaseBytes: Int64
    var duration: Double
    var warnings: [String]
}

struct BackupSnapshot: Identifiable, Hashable {
    var id: String            // nombre de carpeta
    var url: URL
    var manifest: BackupManifest
    var date: Date { manifest.date }
    var filesURL: URL { url.appendingPathComponent("files", isDirectory: true) }
}

struct BackupProgress: Equatable {
    var phase = ""
    var done = 0
    var total = 0
    var bytes: Int64 = 0
    var current = ""
    var fraction: Double? { total > 0 ? Double(done) / Double(total) : nil }
}

// MARK: - Motor (sin interfaz)

enum BackupEngine {
    typealias Report = @Sendable (BackupProgress) -> Void

    static let stampFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static func matches(_ patterns: [String], name: String, relative: String) -> Bool {
        for p in patterns {
            let target = p.contains("/") ? relative : name
            if fnmatch(p, target, 0) == 0 { return true }
        }
        return false
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Hacer una copia

    static func run(job: BackupJob, site: Site, dump: String, cancel: CancelFlag, report: @escaping Report) async throws -> BackupManifest {
        guard let dest = ScopedFolder.open(job.destinationBookmark) else {
            throw ZarpaFTPError.message(String(localized: "No hay acceso a la carpeta de destino. Vuelve a elegirla en la copia."))
        }
        defer { dest.stopAccessingSecurityScopedResource() }

        let fm = FileManager.default
        let jobDir = dest.appendingPathComponent(job.folderName, isDirectory: true)
        try fm.createDirectory(at: jobDir, withIntermediateDirectories: true)

        let started = Date()
        let stamp = stampFormat.string(from: started)
        let partial = jobDir.appendingPathComponent(stamp + ".partial", isDirectory: true)
        let finalDir = jobDir.appendingPathComponent(stamp, isDirectory: true)
        let filesDir = partial.appendingPathComponent("files", isDirectory: true)
        try? fm.removeItem(at: partial)
        try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)

        var progress = BackupProgress(phase: String(localized: "Conectando…"))
        report(progress)
        let client = try await HeadlessConnector.connect(site)
        var warnings: [String] = []
        do {
            let manifest = try await perform(job: job, client: client, dump: dump, jobDir: jobDir, partial: partial,
                                             filesDir: filesDir, started: started, cancel: cancel,
                                             progress: &progress, warnings: &warnings, report: report)
            await client.disconnect()
            try fm.moveItem(at: partial, to: finalDir)
            prune(jobDir: jobDir, keep: job.keep)
            return manifest
        } catch {
            await client.disconnect()
            try? fm.removeItem(at: partial)
            throw error
        }
    }

    private static func perform(job: BackupJob, client: RemoteClient, dump: String, jobDir: URL, partial: URL, filesDir: URL,
                                started: Date, cancel: CancelFlag, progress: inout BackupProgress,
                                warnings: inout [String], report: Report) async throws -> BackupManifest {
        let fm = FileManager.default
        let patterns = job.excludes.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let root = RPath.normalize(job.remotePath)

        // 1. Recorrer el servidor
        progress.phase = String(localized: "Leyendo carpetas del servidor…")
        report(progress)
        var files: [(item: FileItem, rel: String)] = []
        var dirs: [String] = []
        var pending: [(path: String, rel: String)] = [(root, "")]
        while let next = pending.popLast() {
            if cancel.isSet { throw ZarpaFTPError.cancelled }
            let entries: [FileItem]
            do { entries = try await client.list(next.path) }
            catch {
                warnings.append(String(localized: "No se pudo leer \(next.path): \(ZarpaFTPError.describe(error))"))
                continue
            }
            for e in entries where e.name != "." && e.name != ".." {
                let rel = next.rel.isEmpty ? e.name : next.rel + "/" + e.name
                if matches(patterns, name: e.name, relative: rel) { continue }
                if e.isDirectory {
                    if e.isSymlink { continue }
                    dirs.append(rel)
                    pending.append((RPath.join(next.path, e.name), rel))
                } else {
                    files.append((e, rel))
                }
            }
            progress.total = files.count
            progress.current = next.path
            report(progress)
        }
        for d in dirs { try? fm.createDirectory(at: filesDir.appendingPathComponent(d, isDirectory: true), withIntermediateDirectories: true) }

        // 2. Copia anterior (para reutilizar archivos sin cambios con enlaces duros)
        let previous = latestSnapshot(in: jobDir)?.appendingPathComponent("files", isDirectory: true)
        var canLink = previous != nil

        // 3. Descargar
        progress.phase = String(localized: "Copiando archivos…")
        progress.done = 0
        progress.total = files.count
        report(progress)
        var totalBytes: Int64 = 0
        var reused = 0
        var lastReport = Date.distantPast
        for entry in files {
            if cancel.isSet { throw ZarpaFTPError.cancelled }
            let local = filesDir.appendingPathComponent(entry.rel)
            try? fm.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)

            if canLink, let previous {
                let old = previous.appendingPathComponent(entry.rel)
                if let attrs = try? fm.attributesOfItem(atPath: old.path),
                   let size = attrs[.size] as? NSNumber, size.int64Value == entry.item.size,
                   let oldDate = attrs[.modificationDate] as? Date, let newDate = entry.item.modified,
                   abs(oldDate.timeIntervalSince(newDate)) < 2 {
                    do {
                        try fm.linkItem(at: old, to: local)
                        reused += 1
                        totalBytes += entry.item.size
                        progress.done += 1
                        continue
                    } catch { canLink = false }
                }
            }
            do {
                try await client.download(remote: RPath.join(root, entry.rel), to: local, offset: 0,
                                          progress: { _ in }, isCancelled: { cancel.isSet })
                if let m = entry.item.modified { try? fm.setAttributes([.modificationDate: m], ofItemAtPath: local.path) }
                totalBytes += entry.item.size
            } catch {
                if cancel.isSet { throw ZarpaFTPError.cancelled }
                warnings.append("\(entry.rel): \(ZarpaFTPError.describe(error))")
                try? fm.removeItem(at: local)
            }
            progress.done += 1
            progress.bytes = totalBytes
            progress.current = entry.rel
            if Date().timeIntervalSince(lastReport) > 0.25 { lastReport = Date(); report(progress) }
        }
        report(progress)

        // 4. Base de datos
        var dbName: String?
        var dbBytes: Int64 = 0
        if job.includeDatabase, !dump.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if cancel.isSet { throw ZarpaFTPError.cancelled }
            progress.phase = String(localized: "Copiando la base de datos…")
            progress.current = ""
            report(progress)
            if let sftp = client as? SFTPRemoteClient {
                let lower = dump.lowercased()
                let name = (lower.contains("gzip") || lower.contains("| gz") || lower.contains("bzip")) ? "database.sql.gz" : "database.sql"
                let out = partial.appendingPathComponent(name)
                do {
                    dbBytes = try await sftp.runCommand(dump, output: out)
                    if dbBytes == 0 {
                        warnings.append(String(localized: "El comando de la base de datos no devolvió datos."))
                        try? fm.removeItem(at: out)
                    } else { dbName = name }
                } catch {
                    warnings.append(String(localized: "Base de datos: \(ZarpaFTPError.describe(error))"))
                    try? fm.removeItem(at: out)
                }
            } else {
                warnings.append(String(localized: "La base de datos solo se puede copiar con conexiones SFTP (SSH)."))
            }
        }

        let manifest = BackupManifest(date: started, remotePath: root, fileCount: files.count, totalBytes: totalBytes,
                                      reusedFiles: reused, hasDatabase: dbName != nil, databaseFile: dbName,
                                      databaseBytes: dbBytes, duration: Date().timeIntervalSince(started), warnings: warnings)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(manifest).write(to: partial.appendingPathComponent("manifest.json"))
        return manifest
    }

    // MARK: Historial

    static func snapshots(in jobDir: URL) -> [BackupSnapshot] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: jobDir, includingPropertiesForKeys: nil) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var out: [BackupSnapshot] = []
        for url in items where !url.lastPathComponent.hasSuffix(".partial") {
            guard let data = try? Data(contentsOf: url.appendingPathComponent("manifest.json")),
                  let m = try? dec.decode(BackupManifest.self, from: data) else { continue }
            out.append(BackupSnapshot(id: url.lastPathComponent, url: url, manifest: m))
        }
        return out.sorted { $0.date > $1.date }
    }

    private static func latestSnapshot(in jobDir: URL) -> URL? { snapshots(in: jobDir).first?.url }

    private static func prune(jobDir: URL, keep: Int) {
        let all = snapshots(in: jobDir)
        guard keep > 0, all.count > keep else { return }
        for old in all.dropFirst(keep) { try? FileManager.default.removeItem(at: old.url) }
    }

    // MARK: Restaurar

    /// Recorre una carpeta de forma síncrona (el enumerador no puede usarse en contextos async).
    private static func listTree(_ root: URL) -> (dirs: [String], files: [String]) {
        var dirs: [String] = []
        var files: [String] = []
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return (dirs, files) }
        for case let url as URL in en {
            let rel = String(url.path.dropFirst(root.path.count + 1))
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { dirs.append(rel) } else { files.append(rel) }
        }
        return (dirs, files)
    }

    static func restore(snapshot: BackupSnapshot, job: BackupJob, site: Site, target: String, files: Bool,
                        database: Bool, restoreCommand: String, cancel: CancelFlag, report: @escaping Report) async throws {
        guard let dest = ScopedFolder.open(job.destinationBookmark) else {
            throw ZarpaFTPError.message(String(localized: "No hay acceso a la carpeta de destino. Vuelve a elegirla en la copia."))
        }
        defer { dest.stopAccessingSecurityScopedResource() }
        var progress = BackupProgress(phase: String(localized: "Conectando…"))
        report(progress)
        let client = try await HeadlessConnector.connect(site)
        defer { Task { await client.disconnect() } }
        let root = RPath.normalize(target)

        if files {
            progress.phase = String(localized: "Restaurando archivos…")
            let tree = listTree(snapshot.filesURL)
            let dirs = tree.dirs.sorted { $0.count < $1.count }
            let fileList = tree.files
            progress.total = fileList.count
            report(progress)
            try? await client.makeDirectory(root)
            for d in dirs { try? await client.makeDirectory(RPath.join(root, d)) }
            var last = Date.distantPast
            for rel in fileList {
                if cancel.isSet { throw ZarpaFTPError.cancelled }
                try await client.upload(local: snapshot.filesURL.appendingPathComponent(rel), to: RPath.join(root, rel), offset: 0,
                                        progress: { _ in }, isCancelled: { cancel.isSet })
                progress.done += 1
                progress.current = rel
                if Date().timeIntervalSince(last) > 0.25 { last = Date(); report(progress) }
            }
            report(progress)
        }

        if database, let name = snapshot.manifest.databaseFile {
            guard let sftp = client as? SFTPRemoteClient else {
                throw ZarpaFTPError.message(String(localized: "La base de datos solo se puede restaurar con conexiones SFTP (SSH)."))
            }
            guard !restoreCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ZarpaFTPError.message(String(localized: "Falta el comando de restauración de la base de datos."))
            }
            progress.phase = String(localized: "Restaurando la base de datos…")
            progress.current = ""
            progress.done = 0; progress.total = 0
            report(progress)
            let tmp = "/tmp/zarpaftp-restore-\(UUID().uuidString.prefix(8))-\(name)"
            try await client.upload(local: snapshot.url.appendingPathComponent(name), to: tmp, offset: 0,
                                    progress: { _ in }, isCancelled: { cancel.isSet })
            let command = restoreCommand.replacingOccurrences(of: "{file}", with: shellQuote(tmp))
            do {
                _ = try await sftp.runCommandText(command)
                try? await client.deleteFile(tmp)
            } catch {
                try? await client.deleteFile(tmp)
                throw error
            }
        }
    }
}

// MARK: - Gestor (interfaz)

@MainActor
final class BackupManager: ObservableObject {
    static let shared = BackupManager()

    @Published var jobs: [BackupJob] = []
    @Published private(set) var progress: [UUID: BackupProgress] = [:]
    @Published private(set) var snapshotsByJob: [UUID: [BackupSnapshot]] = [:]
    @Published var lastError: [UUID: String] = [:]

    private var flags: [UUID: CancelFlag] = [:]
    private var scheduler: Task<Void, Never>?
    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ZarpaFTP", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("backup-jobs.json")
        if let data = try? Data(contentsOf: fileURL) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            jobs = (try? dec.decode([BackupJob].self, from: data)) ?? []
        }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(jobs) { try? data.write(to: fileURL, options: .atomic) }
    }

    func isRunning(_ id: UUID) -> Bool { progress[id] != nil }
    func site(for job: BackupJob) -> Site? { SiteStore.shared.sites.first { $0.id == job.siteID } }

    // MARK: Trabajos

    func upsert(_ job: BackupJob) {
        if let i = jobs.firstIndex(where: { $0.id == job.id }) { jobs[i] = job } else { jobs.append(job) }
        save()
    }

    func remove(_ job: BackupJob) {
        cancel(job)
        Keychain.delete(account: job.dumpAccount)
        Keychain.delete(account: job.restoreAccount)
        jobs.removeAll { $0.id == job.id }
        snapshotsByJob[job.id] = nil
        save()
    }

    func newJob() -> BackupJob {
        var j = BackupJob()
        j.name = String(localized: "Nueva copia")
        j.siteID = SiteStore.shared.sites.first?.id
        jobs.append(j)
        save()
        return j
    }

    // MARK: Historial

    func refreshSnapshots(for job: BackupJob) {
        guard let dest = ScopedFolder.open(job.destinationBookmark) else { snapshotsByJob[job.id] = []; return }
        defer { dest.stopAccessingSecurityScopedResource() }
        snapshotsByJob[job.id] = BackupEngine.snapshots(in: dest.appendingPathComponent(job.folderName, isDirectory: true))
    }

    func deleteSnapshot(_ snap: BackupSnapshot, of job: BackupJob) {
        guard let dest = ScopedFolder.open(job.destinationBookmark) else { return }
        defer { dest.stopAccessingSecurityScopedResource() }
        try? FileManager.default.removeItem(at: snap.url)
        snapshotsByJob[job.id] = BackupEngine.snapshots(in: dest.appendingPathComponent(job.folderName, isDirectory: true))
    }

    // MARK: Ejecución

    func runNow(_ job: BackupJob) {
        guard !isRunning(job.id) else { return }
        guard let site = site(for: job) else {
            lastError[job.id] = String(localized: "Elige un sitio para esta copia.")
            return
        }
        guard job.destinationBookmark != nil else {
            lastError[job.id] = String(localized: "Elige una carpeta de destino.")
            return
        }
        lastError[job.id] = nil
        let flag = CancelFlag()
        flags[job.id] = flag
        progress[job.id] = BackupProgress(phase: String(localized: "Preparando…"))
        let dump = Keychain.get(account: job.dumpAccount) ?? ""
        let jobCopy = job
        Task {
            var message = ""
            var ok = true
            do {
                let manifest = try await BackupEngine.run(job: jobCopy, site: site, dump: dump, cancel: flag) { p in
                    Task { @MainActor in if self.progress[jobCopy.id] != nil { self.progress[jobCopy.id] = p } }
                }
                ok = manifest.warnings.isEmpty
                message = String(localized: "\(manifest.fileCount) archivos · \(Format.bytes(manifest.totalBytes))")
                if !manifest.warnings.isEmpty {
                    let n = manifest.warnings.count
                    message += " · " + String(localized: "\(n) avisos")
                    lastError[jobCopy.id] = manifest.warnings.prefix(5).joined(separator: "\n")
                }
            } catch {
                ok = false
                message = ZarpaFTPError.describe(error)
                if case ZarpaFTPError.cancelled = error { message = String(localized: "Cancelada") } else { lastError[jobCopy.id] = message }
            }
            finish(jobCopy.id, ok: ok, message: message)
        }
    }

    private func finish(_ id: UUID, ok: Bool, message: String) {
        progress[id] = nil
        flags[id] = nil
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[i].lastRun = Date()
        jobs[i].lastOK = ok
        jobs[i].lastMessage = message
        save()
        refreshSnapshots(for: jobs[i])
        if let latest = snapshotsByJob[id]?.max(by: { $0.date < $1.date }), Date().timeIntervalSince(latest.date) < 600 {
            MirrorStore.shared.mirror(job: jobs[i], snapshot: latest)
        }
        if message != String(localized: "Cancelada") {
            let title = ok ? String(localized: "Copia completada") : String(localized: "La copia necesita atención")
            Notifier.post(title: title, body: "\(jobs[i].displayName): \(message)", id: "backup-\(id)")
        }
    }

    func cancel(_ job: BackupJob) { flags[job.id]?.set() }

    // MARK: Restaurar

    func restore(_ snap: BackupSnapshot, of job: BackupJob, target: String, files: Bool, database: Bool) {
        guard !isRunning(job.id), let site = site(for: job) else { return }
        lastError[job.id] = nil
        let flag = CancelFlag()
        flags[job.id] = flag
        progress[job.id] = BackupProgress(phase: String(localized: "Preparando…"))
        let restoreCommand = Keychain.get(account: job.restoreAccount) ?? ""
        Task {
            var message = ""
            var ok = true
            do {
                try await BackupEngine.restore(snapshot: snap, job: job, site: site, target: target, files: files,
                                               database: database, restoreCommand: restoreCommand, cancel: flag) { p in
                    Task { @MainActor in if self.progress[job.id] != nil { self.progress[job.id] = p } }
                }
                message = String(localized: "Restauración completada")
            } catch {
                ok = false
                message = ZarpaFTPError.describe(error)
                lastError[job.id] = message
            }
            progress[job.id] = nil
            flags[job.id] = nil
            Notifier.post(title: ok ? String(localized: "Restauración completada") : String(localized: "La restauración ha fallado"),
                          body: "\(job.displayName): \(message)", id: "restore-\(job.id)")
        }
    }

    // MARK: Programación

    func startScheduler() {
        guard scheduler == nil else { return }
        BackgroundActivity.begin()
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                self?.runDueJobs()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    private func runDueJobs() {
        guard progress.isEmpty else { return }          // de una en una
        let now = Date()
        for job in jobs where job.enabled {
            guard let every = job.schedule.interval else { continue }
            if let last = job.lastRun, now.timeIntervalSince(last) < every { continue }
            runNow(job)
            return
        }
    }
}
