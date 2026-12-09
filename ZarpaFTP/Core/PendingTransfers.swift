import Foundation

/// Transferencia pendiente guardada en disco para poder reanudarla tras cerrar la app.
struct PersistedTransfer: Codable, Identifiable, Hashable {
    var id = UUID()
    var isUpload: Bool
    var localPath: String
    var remotePath: String
    var total: Int64
    var remoteModified: Date?
}

/// Cola persistente: guarda lo que quedó sin terminar, por servidor.
final class PendingTransferStore: @unchecked Sendable {
    static let shared = PendingTransferStore()

    private let lock = NSLock()
    private var entries: [String: [PersistedTransfer]] = [:]
    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ZarpaFTP", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("pending_transfers.json")
        if let data = try? Data(contentsOf: fileURL),
           let dict = try? JSONDecoder().decode([String: [PersistedTransfer]].self, from: data) {
            entries = dict
        }
    }

    func load(_ siteKey: String) -> [PersistedTransfer] {
        lock.lock(); defer { lock.unlock() }
        return entries[siteKey] ?? []
    }

    func save(_ items: [PersistedTransfer], for siteKey: String) {
        lock.lock()
        if items.isEmpty { entries.removeValue(forKey: siteKey) } else { entries[siteKey] = items }
        let snapshot = entries
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: fileURL, options: .atomic) }
    }
}
