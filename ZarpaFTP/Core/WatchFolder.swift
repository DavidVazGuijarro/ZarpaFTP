import Foundation

// MARK: - Modelos

struct WatchJob: Identifiable, Codable, Hashable {
    var id = UUID()
    var name = ""
    var siteID: UUID?
    var localBookmark: Data?
    var localName = ""
    var remotePath = "/"
    var excludes = ".git\nnode_modules\n.DS_Store\n*.swp\n*~\n.idea"
    var uploadExisting = false
    var enabled = false

    var displayName: String { name.isEmpty ? String(localized: "Carpeta sin nombre") : name }
}

struct WatchEvent: Identifiable {
    let id = UUID()
    let date: Date
    let text: String
    let ok: Bool
}

struct WatchStatus {
    var running = false
    var uploaded = 0
    var events: [WatchEvent] = []
    var error: String?
}

private struct FileSig: Equatable {
    var size: Int64
    var mtime: TimeInterval
}

// MARK: - Motor

enum WatchEngine {
    typealias Log = @Sendable (_ text: String, _ ok: Bool, _ isUpload: Bool) -> Void

    private static func scan(_ root: URL, patterns: [String]) -> [String: FileSig] {
        var out: [String: FileSig] = [:]
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: []) else { return out }
        let base = root.path.count + 1
        for case let url as URL in en {
            let name = url.lastPathComponent
            let rel = String(url.path.dropFirst(base))
            let values = try? url.resourceValues(forKeys: Set(keys))
            if BackupEngine.matches(patterns, name: name, relative: rel) {
                if values?.isDirectory == true { en.skipDescendants() }
                continue
            }
            if values?.isSymbolicLink == true { continue }
            if values?.isDirectory == true { continue }
            out[rel] = FileSig(size: Int64(values?.fileSize ?? 0), mtime: values?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
        return out
    }

    /// Bucle principal: detecta archivos nuevos o modificados y los sube cuando dejan de cambiar.
    static func run(job: WatchJob, site: Site, log: @escaping Log) async {
        guard let root = ScopedFolder.open(job.localBookmark) else {
            log(String(localized: "No hay acceso a la carpeta local. Vuelve a elegirla."), false, false)
            return
        }
        defer { root.stopAccessingSecurityScopedResource() }
        let patterns = job.excludes.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let remoteRoot = RPath.normalize(job.remotePath)

        var known: [String: FileSig] = job.uploadExisting ? [:] : scan(root, patterns: patterns)
        var pending: [String: FileSig] = [:]
        var client: RemoteClient?
        var madeDirs: Set<String> = []
        var backoffUntil = Date.distantPast

        func disconnect() async { if let c = client { await c.disconnect() }; client = nil; madeDirs = [] }
        log(String(localized: "Vigilando la carpeta"), true, false)

        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { break }
            if Date() < backoffUntil { continue }
            let now = scan(root, patterns: patterns)
            let changed = now.filter { known[$0.key] != $0.value }
            pending = pending.filter { now[$0.key] != nil }
            for (rel, sig) in changed.sorted(by: { $0.key < $1.key }) {
                if Task.isCancelled { break }
                guard pending[rel] == sig else { pending[rel] = sig; continue }   // espera a que se estabilice
                do {
                    if client == nil { client = try await HeadlessConnector.connect(site) }
                    guard let c = client else { continue }
                    let remote = RPath.join(remoteRoot, rel)
                    // Crear carpetas intermedias
                    var acc = remoteRoot
                    for part in rel.split(separator: "/").dropLast() {
                        acc = RPath.join(acc, String(part))
                        if !madeDirs.contains(acc) { try? await c.makeDirectory(acc); madeDirs.insert(acc) }
                    }
                    try await c.upload(local: root.appendingPathComponent(rel), to: remote, offset: 0, progress: { _ in }, isCancelled: { false })
                    known[rel] = sig
                    pending[rel] = nil
                    log(rel, true, true)
                } catch {
                    log("\(rel): \(ZarpaFTPError.describe(error))", false, false)
                    await disconnect()
                    backoffUntil = Date().addingTimeInterval(15)
                    break
                }
            }
        }
        await disconnect()
        log(String(localized: "Vigilancia detenida"), true, false)
    }
}

// MARK: - Gestor

@MainActor
final class WatchManager: ObservableObject {
    static let shared = WatchManager()

    @Published var jobs: [WatchJob] = [] { didSet { save() } }
    @Published private(set) var status: [UUID: WatchStatus] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ZarpaFTP", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("watch-jobs.json")
        if let data = try? Data(contentsOf: fileURL) { jobs = (try? JSONDecoder().decode([WatchJob].self, from: data)) ?? [] }
    }

    private func save() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(jobs) { try? d.write(to: fileURL, options: .atomic) }
    }

    func state(_ id: UUID) -> WatchStatus { status[id] ?? WatchStatus() }
    func site(for job: WatchJob) -> Site? { SiteStore.shared.sites.first { $0.id == job.siteID } }

    func startEnabled() {
        BackgroundActivity.begin()
        for job in jobs where job.enabled { start(job) }
    }

    func start(_ job: WatchJob) {
        guard tasks[job.id] == nil else { return }
        guard let site = site(for: job) else { record(job.id, String(localized: "Elige un sitio para esta carpeta."), ok: false); return }
        guard job.localBookmark != nil else { record(job.id, String(localized: "Elige la carpeta local."), ok: false); return }
        var st = state(job.id); st.running = true; st.error = nil; status[job.id] = st
        let id = job.id
        tasks[id] = Task.detached { [weak self] in
            await WatchEngine.run(job: job, site: site) { text, ok, isUpload in
                Task { @MainActor in self?.record(id, text, ok: ok, countsAsUpload: isUpload) }
            }
            await MainActor.run { self?.finished(id) }
        }
    }

    func stop(_ job: WatchJob) {
        tasks[job.id]?.cancel()
    }

    private func finished(_ id: UUID) {
        tasks[id] = nil
        var st = state(id); st.running = false; status[id] = st
    }

    private func record(_ id: UUID, _ text: String, ok: Bool, countsAsUpload: Bool = false) {
        var st = state(id)
        st.events.insert(WatchEvent(date: Date(), text: text, ok: ok), at: 0)
        if st.events.count > 60 { st.events.removeLast(st.events.count - 60) }
        if countsAsUpload && !text.isEmpty { st.uploaded += 1 }
        st.error = ok ? nil : text
        status[id] = st
    }

    func remove(_ job: WatchJob) {
        stop(job)
        jobs.removeAll { $0.id == job.id }
        status[job.id] = nil
    }
}
