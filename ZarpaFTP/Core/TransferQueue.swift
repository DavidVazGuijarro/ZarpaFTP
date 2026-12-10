import Foundation
import AppKit

enum TransferDirection { case upload, download }

enum ConflictDecision { case overwrite, skip, resume, rename }

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}

/// Transmite el progreso a la interfaz como mucho cada 0,2 s, sin saturar el hilo principal.
final class ProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var lastTime = Date()
    private var lastBytes: Int64
    private weak var job: TransferJob?

    init(job: TransferJob, startBytes: Int64) {
        self.job = job
        self.lastBytes = startBytes
    }

    func update(_ bytes: Int64) {
        lock.lock()
        let now = Date()
        let dt = now.timeIntervalSince(lastTime)
        guard dt >= 0.2 else { lock.unlock(); return }
        let rate = Double(bytes - lastBytes) / dt
        lastTime = now
        lastBytes = bytes
        lock.unlock()
        guard let target = job else { return }
        Task { @MainActor in
            target.transferred = bytes
            target.speed = target.speed == 0 ? rate : target.speed * 0.6 + rate * 0.4
        }
    }
}

@MainActor
final class TransferJob: ObservableObject, Identifiable {
    enum State: Equatable {
        case queued, running, done, cancelled
        case failed(String)
        case skipped(String)

        var isFinished: Bool {
            switch self {
            case .queued, .running: return false
            default: return true
            }
        }

        /// Se puede quitar de la lista con "Limpiar" (los fallidos se conservan para reintentar).
        var isClearable: Bool {
            switch self {
            case .done, .cancelled, .skipped, .failed: return true
            default: return false
            }
        }
    }

    let id = UUID()
    let direction: TransferDirection
    let localURL: URL
    let remotePath: String
    let name: String
    let total: Int64
    let remoteModified: Date?
    /// Sincronización: el usuario ya decidió sobrescribir, no se pregunta.
    var forceOverwrite = false
    /// Reanudación de la sesión anterior: continuar donde se quedó sin preguntar.
    var preferResume = false

    @Published var state: State = .queued { didSet { onStateChange?() } }
    var onStateChange: (() -> Void)?
    @Published var transferred: Int64 = 0
    @Published var speed: Double = 0
    private(set) var cancelFlag = CancelFlag()

    init(direction: TransferDirection, localURL: URL, remotePath: String, total: Int64, remoteModified: Date? = nil) {
        self.direction = direction
        self.localURL = localURL
        self.remotePath = remotePath
        self.total = total
        self.remoteModified = remoteModified
        self.name = direction == .upload ? localURL.lastPathComponent : RPath.lastComponent(remotePath)
    }

    var fraction: Double {
        guard total > 0 else { return state == .done ? 1 : 0 }
        return min(1, Double(transferred) / Double(total))
    }

    /// Ya se ha reintentado solo una vez tras un error pasajero.
    var autoRetried = false

    func resetForRetry() {
        state = .queued
        transferred = 0
        speed = 0
        cancelFlag = CancelFlag()
    }
}

struct ConflictRequest: Identifiable {
    let id = UUID()
    let fileName: String
    let direction: TransferDirection
    let localSize: Int64
    let remoteSize: Int64
    let resolve: (ConflictDecision, Bool) -> Void
}

@MainActor
final class TransferQueue: ObservableObject {
    @Published private(set) var jobs: [TransferJob] = [] {
        didSet {
            // La lista y los contadores se refrescan cuando cambia el estado de cualquier transferencia.
            for job in jobs where job.onStateChange == nil {
                job.onStateChange = { [weak self] in self?.objectWillChange.send() }
            }
        }
    }
    @Published var pendingConflict: ConflictRequest?
    @Published private(set) var isPlanning = false
    /// Transferencias que quedaron a medias en la sesión anterior con este servidor.
    @Published private(set) var resumable: [PersistedTransfer] = []
    /// Servidor al que pertenece la cola (para guardarla en disco).
    var siteKey: String?

    /// Fábrica de clientes nuevos para transferencias en paralelo (una conexión por transferencia).
    var makeClient: (() -> RemoteClient)?
    var onIdle: (() -> Void)?

    private let settings = AppSettings.shared
    private var running = 0
    private var idleClients: [RemoteClient] = []
    private var stickyDecision: ConflictDecision?
    private var activity: NSObjectProtocol?

    var activeCount: Int { jobs.filter { !$0.state.isFinished }.count }

    // MARK: Planificar

    func enqueueUploads(_ urls: [URL], toRemoteDir dir: String, using client: RemoteClient) async {
        isPlanning = true
        defer { isPlanning = false }
        for url in urls {
            await planUpload(url, remoteDir: dir, client: client)
        }
        pump()
    }

    private func planUpload(_ url: URL, remoteDir: String, client: RemoteClient) async {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        if values?.isSymbolicLink == true && values?.isDirectory == true { return }   // evita bucles
        let target = RPath.join(remoteDir, url.lastPathComponent)
        if values?.isDirectory == true {
            try? await client.makeDirectory(target)   // si ya existe, seguimos
            let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                await planUpload(child, remoteDir: target, client: client)
            }
        } else {
            let size = Int64(values?.fileSize ?? 0)
            jobs.append(TransferJob(direction: .upload, localURL: url, remotePath: target, total: size))
        }
    }

    func enqueueDownloads(_ items: [FileItem], toLocalDir dir: URL, using client: RemoteClient) async {
        isPlanning = true
        defer { isPlanning = false }
        for item in items {
            await planDownload(item, localDir: dir, client: client)
        }
        pump()
    }

    private func planDownload(_ item: FileItem, localDir: URL, client: RemoteClient) async {
        let dest = localDir.appendingPathComponent(item.name)
        if item.isDirectory && !item.isSymlink {
            try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            let children = (try? await client.list(item.path)) ?? []
            for child in children.sorted(by: { $0.name < $1.name }) {
                await planDownload(child, localDir: dest, client: client)
            }
        } else {
            jobs.append(TransferJob(direction: .download, localURL: dest, remotePath: item.path,
                                    total: item.size, remoteModified: item.modified))
        }
    }

    // MARK: Cola persistente

    func loadResumable() {
        guard let key = siteKey else { resumable = []; return }
        resumable = PendingTransferStore.shared.load(key)
    }

    func resumePending() {
        let items = resumable
        resumable = []
        for p in items {
            let job = TransferJob(direction: p.isUpload ? .upload : .download,
                                  localURL: URL(fileURLWithPath: p.localPath),
                                  remotePath: p.remotePath, total: p.total, remoteModified: p.remoteModified)
            job.preferResume = true
            jobs.append(job)
        }
        persist()
        pump()
    }

    func discardPending() {
        resumable = []
        if let key = siteKey { PendingTransferStore.shared.save([], for: key) }
    }

    /// Guarda en disco lo que no ha terminado (en cola, en marcha o fallido).
    private func persist() {
        guard let key = siteKey else { return }
        let unfinished = jobs.filter { job in
            switch job.state {
            case .queued, .running, .failed: return true
            default: return false
            }
        }.map {
            PersistedTransfer(isUpload: $0.direction == .upload, localPath: $0.localURL.path,
                              remotePath: $0.remotePath, total: $0.total, remoteModified: $0.remoteModified)
        }
        PendingTransferStore.shared.save(unfinished + resumable, for: key)
    }

    // MARK: Sincronización

    /// Encola transferencias exactas (origen -> destino) decididas por la sincronización.
    func enqueueSync(uploads: [(local: URL, remote: String, size: Int64)],
                     downloads: [(remote: String, local: URL, size: Int64, modified: Date?)],
                     remoteDirs: [String], using client: RemoteClient) async {
        isPlanning = true
        defer { isPlanning = false }
        for dir in remoteDirs.sorted(by: { $0.count < $1.count }) {
            try? await client.makeDirectory(dir)    // si ya existe, seguimos
        }
        for up in uploads {
            let job = TransferJob(direction: .upload, localURL: up.local, remotePath: up.remote, total: up.size)
            job.forceOverwrite = true
            jobs.append(job)
        }
        for down in downloads {
            try? FileManager.default.createDirectory(at: down.local.deletingLastPathComponent(), withIntermediateDirectories: true)
            let job = TransferJob(direction: .download, localURL: down.local, remotePath: down.remote,
                                  total: down.size, remoteModified: down.modified)
            job.forceOverwrite = true
            jobs.append(job)
        }
        pump()
    }

    // MARK: Control

    func cancel(_ job: TransferJob) {
        switch job.state {
        case .queued: job.state = .cancelled
        case .running: job.cancelFlag.set()
        default: break
        }
        updateBadge()
        persist()
    }

    func cancelAll() {
        for job in jobs { cancel(job) }
        // Si había un diálogo de conflicto abierto, se resuelve como «omitir» para que los trabajos en espera terminen.
        if let conflict = pendingConflict { conflict.resolve(.skip, true) }
    }

    func retry(_ job: TransferJob) {
        guard job.state.isFinished, job.state != .done else { return }
        job.resetForRetry()
        pump()
    }

    func retryFailed() {
        for job in jobs { if case .failed = job.state { job.resetForRetry() } }
        pump()
    }

    func clearFinished() {
        jobs.removeAll { $0.state.isClearable }
        updateBadge()
        persist()
    }

    func reset() {
        persist()                       // lo pendiente se podrá reanudar al volver a conectar
        siteKey = nil
        cancelAll()
        jobs.removeAll()
        resumable = []
        let clients = idleClients
        idleClients = []
        Task { for c in clients { await c.disconnect() } }
        makeClient = nil
        stickyDecision = nil
    }

    // MARK: Ejecución

    private func pump() {
        while running < max(1, settings.parallelTransfers),
              let job = jobs.first(where: { $0.state == .queued }) {
            job.state = .running
            running += 1
            beginActivity()
            Task { await self.run(job) }
        }
        SpeedLimits.shared.setActive(running)
        updateBadge()
        persist()
        if running == 0 && !jobs.contains(where: { $0.state == .queued }) { batchFinished() }
    }

    private func run(_ job: TransferJob) async {
        var client: RemoteClient?
        do {
            let c = try await acquireClient()
            client = c
            try await execute(job, client: c)
            idleClients.append(c)
        } catch {
            var wasCancelled = job.cancelFlag.isSet
            if let e = error as? ZarpaFTPError, case .cancelled = e { wasCancelled = true }
            if wasCancelled {
                job.state = .cancelled
            } else if !job.autoRetried, ZarpaFTPError.isTransientSFTP(error) {
                // Un reintento automático con una conexión nueva antes de dar el error.
                job.autoRetried = true
                job.resetForRetry()
            } else {
                job.state = .failed(ZarpaFTPError.describe(error))
            }
            if let client { Task { await client.disconnect() } }   // no reutilizamos una conexión con error
        }
        running -= 1
        pump()
    }

    private func acquireClient() async throws -> RemoteClient {
        if let c = idleClients.popLast() { return c }
        guard let makeClient else { throw ZarpaFTPError.notConnected }
        let c = makeClient()
        // Sin límite de espera, una conexión que no responde dejaba la cola parada para siempre.
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { _ = try await c.connect() }
            group.addTask {
                try await Task.sleep(nanoseconds: 30_000_000_000)
                throw ZarpaFTPError.message(String(localized: "El servidor no responde al abrir otra conexión. Baja las transferencias en paralelo en Ajustes."))
            }
            try await group.next()
            group.cancelAll()
        }
        return c
    }

    private func execute(_ job: TransferJob, client: RemoteClient) async throws {
        var offset: Int64 = 0
        var localURL = job.localURL
        var remotePath = job.remotePath

        switch job.direction {
        case .upload:
            if let existing = try await client.fileSize(remotePath) {
                if job.cancelFlag.isSet { throw ZarpaFTPError.cancelled }
                let decision = await resolve(job, localSize: job.total, remoteSize: existing)
                if job.cancelFlag.isSet { throw ZarpaFTPError.cancelled }
                switch decision {
                case .skip:
                    job.state = .skipped(String(localized: "Ya existe"))
                    return
                case .overwrite:
                    offset = 0
                case .resume:
                    if existing == job.total { job.state = .skipped(String(localized: "Ya estaba completo")); return }
                    offset = existing < job.total ? existing : 0
                case .rename:
                    remotePath = try await uniqueRemotePath(remotePath, client: client)
                }
            }
        case .download:
            if let existing = LocalFS.size(of: localURL) {
                let decision = await resolve(job, localSize: existing, remoteSize: job.total)
                switch decision {
                case .skip:
                    job.state = .skipped(String(localized: "Ya existe"))
                    return
                case .overwrite:
                    offset = 0
                case .resume:
                    if existing == job.total { job.state = .skipped(String(localized: "Ya estaba completo")); return }
                    offset = existing < job.total ? existing : 0
                case .rename:
                    localURL = LocalFS.uniqueURL(for: localURL)
                }
            }
        }

        job.transferred = offset
        let relay = ProgressRelay(job: job, startBytes: offset)
        let flag = job.cancelFlag
        let progress: ProgressHandler = { relay.update($0) }
        let cancelled: CancelCheck = { flag.isSet }

        switch job.direction {
        case .upload:
            try await client.upload(local: localURL, to: remotePath, offset: offset, progress: progress, isCancelled: cancelled)
        case .download:
            try await client.download(remote: remotePath, to: localURL, offset: offset, progress: progress, isCancelled: cancelled)
            if settings.preserveModificationDates, let date = job.remoteModified {
                try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: localURL.path)
            }
        }
        job.transferred = job.total
        job.speed = 0
        job.state = .done
    }

    private func resolve(_ job: TransferJob, localSize: Int64, remoteSize: Int64) async -> ConflictDecision {
        if job.forceOverwrite { return .overwrite }
        if job.preferResume { return .resume }
        return await decide(name: job.name, localSize: localSize, remoteSize: remoteSize, direction: job.direction)
    }

    private func uniqueRemotePath(_ path: String, client: RemoteClient) async throws -> String {
        let dir = RPath.parent(path)
        let name = RPath.lastComponent(path) as NSString
        let ext = name.pathExtension
        let base = name.deletingPathExtension
        var n = 2
        while true {
            let candidate = RPath.join(dir, ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            if try await client.fileSize(candidate) == nil { return candidate }
            n += 1
        }
    }

    // MARK: Conflictos

    private func decide(name: String, localSize: Int64, remoteSize: Int64, direction: TransferDirection) async -> ConflictDecision {
        switch settings.existingFilePolicy {
        case .overwrite: return .overwrite
        case .skip: return .skip
        case .resume: return .resume
        case .rename: return .rename
        case .ask:
            if let sticky = stickyDecision { return sticky }
            // Un solo diálogo a la vez
            while pendingConflict != nil { try? await Task.sleep(nanoseconds: 150_000_000) }
            if let sticky = stickyDecision { return sticky }
            var answered = false
            return await withCheckedContinuation { (cont: CheckedContinuation<ConflictDecision, Never>) in
                pendingConflict = ConflictRequest(fileName: name, direction: direction,
                                                  localSize: localSize, remoteSize: remoteSize) { [weak self] decision, applyToAll in
                    guard !answered else { return }
                    answered = true
                    if applyToAll { self?.stickyDecision = decision }
                    self?.pendingConflict = nil
                    cont.resume(returning: decision)
                }
            }
        }
    }

    // MARK: Fin de lote, actividad y badge

    private func beginActivity() {
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                         reason: String(localized: "Transfiriendo archivos"))
    }

    private func batchFinished() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        stickyDecision = nil
        let clients = idleClients
        idleClients = []
        Task { for c in clients { await c.disconnect() } }
        updateBadge()
        onIdle?()
    }

    private func updateBadge() {
        let remaining = activeCount
        NSApp?.dockTile.badgeLabel = remaining > 0 ? "\(remaining)" : nil
    }
}
