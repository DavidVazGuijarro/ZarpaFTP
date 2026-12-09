import Foundation

/// Límites globales de velocidad (KB/s, 0 = sin límite), compartidos por todas las transferencias.
/// El límite total se reparte entre las transferencias que están en marcha.
final class SpeedLimits: @unchecked Sendable {
    static let shared = SpeedLimits()

    private let lock = NSLock()
    private var uploadBytes: Int64 = 0
    private var downloadBytes: Int64 = 0
    private var active = 1

    func configure(uploadKB: Int, downloadKB: Int) {
        lock.lock()
        uploadBytes = Int64(max(0, uploadKB)) * 1024
        downloadBytes = Int64(max(0, downloadKB)) * 1024
        lock.unlock()
    }

    func setActive(_ count: Int) {
        lock.lock(); active = max(1, count); lock.unlock()
    }

    /// Bytes por segundo permitidos a UNA transferencia (0 = sin límite).
    func perTransfer(upload: Bool) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let total = upload ? uploadBytes : downloadBytes
        guard total > 0 else { return 0 }
        return max(1024, total / Int64(active))
    }
}

/// Frena un bucle de transferencia (SFTP) para respetar el límite.
final class Throttle: @unchecked Sendable {
    private let upload: Bool
    private var start = Date()
    private var moved: Int64 = 0
    private var lastLimit: Int64 = 0

    init(upload: Bool) { self.upload = upload }

    /// Llamar después de mover `bytes`; duerme lo necesario para no pasar del límite.
    func pace(_ bytes: Int) async throws {
        let limit = SpeedLimits.shared.perTransfer(upload: upload)
        if limit != lastLimit {
            lastLimit = limit
            start = Date()
            moved = 0
        }
        guard limit > 0 else { return }
        moved += Int64(bytes)
        let expected = Double(moved) / Double(limit)
        let elapsed = Date().timeIntervalSince(start)
        if expected > elapsed {
            try await Task.sleep(nanoseconds: UInt64((expected - elapsed) * 1_000_000_000))
        }
    }
}
