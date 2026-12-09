import Foundation

/// Estado de una vista previa (Quick Look). Para archivos remotos se descarga a una carpeta temporal.
@MainActor
final class PreviewModel: ObservableObject, Identifiable {
    enum State: Equatable {
        case loading(Double)
        case ready(URL)
        case failed(String)
    }

    let id = UUID()
    let name: String
    @Published var state: State
    private var tempDirectory: URL?
    private var task: Task<Void, Never>?
    private let cancelFlag = CancelFlag()
    private static let maxBytes: Int64 = 200 * 1024 * 1024

    /// Vista previa de un archivo del Mac.
    init(localURL: URL) {
        name = localURL.lastPathComponent
        state = .ready(localURL)
    }

    /// Vista previa de un archivo del servidor.
    init(remote item: FileItem, makeClient: (() -> RemoteClient)?) {
        name = item.name
        state = .loading(0)
        guard let makeClient else { state = .failed(String(localized: "No hay conexión con el servidor.")); return }
        if item.size > Self.maxBytes {
            state = .failed(String(localized: "El archivo es demasiado grande para la vista previa (máximo 200 MB). Descárgalo para verlo."))
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zarpaftp-preview-" + UUID().uuidString.prefix(8), isDirectory: true)
        tempDirectory = dir
        let local = dir.appendingPathComponent(item.name)
        let total = max(item.size, 1)
        let flag = cancelFlag
        task = Task { [weak self] in
            let client = makeClient()
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                _ = try await client.connect()
                try await client.download(remote: item.path, to: local, offset: 0, progress: { bytes in
                    Task { @MainActor in
                        if let self, case .loading = self.state { self.state = .loading(min(1, Double(bytes) / Double(total))) }
                    }
                }, isCancelled: { flag.isSet })
                await client.disconnect()
                self?.state = .ready(local)
            } catch {
                await client.disconnect()
                if flag.isSet { return }
                self?.state = .failed(ZarpaFTPError.describe(error))
            }
        }
    }

    /// Cancela la descarga y borra el temporal.
    func cleanUp() {
        cancelFlag.set()
        task?.cancel()
        if let tempDirectory { try? FileManager.default.removeItem(at: tempDirectory) }
    }
}
