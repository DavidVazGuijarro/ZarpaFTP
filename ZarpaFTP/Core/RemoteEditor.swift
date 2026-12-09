import Foundation
import AppKit

/// Un archivo del servidor abierto en un editor local. Al guardar, se vuelve a subir solo.
@MainActor
final class RemoteEditSession: ObservableObject, Identifiable {
    enum State: Equatable {
        case downloading
        case editing
        case uploading
        case synced
        case failed(String)
    }

    let id = UUID()
    let remotePath: String
    let localURL: URL
    let name: String
    @Published var state: State = .downloading
    @Published var lastSync: Date?

    // Última versión conocida del archivo local (para detectar que se ha guardado)
    fileprivate var knownModified: Date?
    fileprivate var knownSize: Int64 = -1
    fileprivate var candidateModified: Date?
    fileprivate var candidateSize: Int64 = -1

    init(remotePath: String, localURL: URL) {
        self.remotePath = remotePath
        self.localURL = localURL
        self.name = localURL.lastPathComponent
    }
}

@MainActor
final class RemoteEditor: ObservableObject {
    @Published private(set) var sessions: [RemoteEditSession] = []
    var makeClient: (() -> RemoteClient)?

    private var timer: Timer?
    private let maxBytes: Int64 = 50 * 1024 * 1024

    /// Carpeta de trabajo: Descargas es accesible con el sandbox y otros editores pueden leerla.
    static var baseDirectory: URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return downloads.appendingPathComponent("ZarpaFTP Edit", isDirectory: true)
    }

    /// Borra restos de sesiones antiguas (más de 7 días).
    static func cleanOldFiles() {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: baseDirectory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let limit = Date().addingTimeInterval(-7 * 86_400)
        for dir in dirs {
            if let date = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, date < limit {
                try? fm.removeItem(at: dir)
            }
        }
    }

    // MARK: Abrir

    /// Descarga el archivo y lo abre. `appURL` = editor concreto (nil = el predeterminado).
    func edit(_ item: FileItem, appURL: URL?) async throws {
        guard let make = makeClient else { throw ZarpaFTPError.notConnected }
        if item.size > maxBytes {
            throw ZarpaFTPError.message(String(localized: "El archivo es demasiado grande para editarlo directamente (máximo 50 MB)."))
        }
        if let existing = sessions.first(where: { $0.remotePath == item.path }) {
            open(existing.localURL, with: appURL)
            return
        }
        let dir = Self.baseDirectory.appendingPathComponent(UUID().uuidString.prefix(8).lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let local = dir.appendingPathComponent(item.name)
        let session = RemoteEditSession(remotePath: item.path, localURL: local)
        sessions.append(session)

        let client = make()
        do {
            _ = try await client.connect()
            try await client.download(remote: item.path, to: local, offset: 0, progress: { _ in }, isCancelled: { false })
            await client.disconnect()
        } catch {
            await client.disconnect()
            sessions.removeAll { $0.id == session.id }
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        let attrs = fileState(local)
        session.knownModified = attrs.modified
        session.knownSize = attrs.size
        session.state = .editing
        open(local, with: appURL)
        startTimer()
    }

    private func open(_ url: URL, with appURL: URL?) {
        if let appURL {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Vigilar cambios

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func fileState(_ url: URL) -> (modified: Date?, size: Int64) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.modificationDate] as? Date, (attrs?[.size] as? NSNumber)?.int64Value ?? -1)
    }

    private func tick() {
        for session in sessions where session.state == .editing || session.state == .synced {
            let now = fileState(session.localURL)
            if now.modified == session.knownModified && now.size == session.knownSize { continue }
            // Esperamos a que el archivo se quede quieto dos comprobaciones seguidas (el editor puede estar escribiendo)
            if now.modified == session.candidateModified && now.size == session.candidateSize {
                session.knownModified = now.modified
                session.knownSize = now.size
                Task { await upload(session) }
            } else {
                session.candidateModified = now.modified
                session.candidateSize = now.size
            }
        }
    }

    private func upload(_ session: RemoteEditSession) async {
        guard let make = makeClient else { session.state = .failed(String(localized: "No hay conexión con el servidor.")); return }
        session.state = .uploading
        let client = make()
        do {
            _ = try await client.connect()
            try await client.upload(local: session.localURL, to: session.remotePath, offset: 0, progress: { _ in }, isCancelled: { false })
            await client.disconnect()
            session.lastSync = Date()
            session.state = .synced
        } catch {
            await client.disconnect()
            session.state = .failed(ZarpaFTPError.describe(error))
            // Reintentará en cuanto el archivo vuelva a cambiar
            session.knownModified = nil
        }
    }

    // MARK: Terminar

    /// Sube los cambios pendientes y borra la copia local.
    func finish(_ session: RemoteEditSession) async {
        let now = fileState(session.localURL)
        if now.modified != session.knownModified || now.size != session.knownSize {
            session.knownModified = now.modified
            session.knownSize = now.size
            await upload(session)
        }
        if case .failed = session.state { return }     // no borramos si no se pudo subir
        try? FileManager.default.removeItem(at: session.localURL.deletingLastPathComponent())
        sessions.removeAll { $0.id == session.id }
        if sessions.isEmpty { timer?.invalidate(); timer = nil }
    }

    func finishAll() async {
        for s in sessions { await finish(s) }
    }

    func discard(_ session: RemoteEditSession) {
        try? FileManager.default.removeItem(at: session.localURL.deletingLastPathComponent())
        sessions.removeAll { $0.id == session.id }
        if sessions.isEmpty { timer?.invalidate(); timer = nil }
    }
}
