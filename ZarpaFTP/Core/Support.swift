import Foundation
import ServiceManagement
import AppKit
import CryptoKit
import UniformTypeIdentifiers

// MARK: - Ajustes de la app

enum ExistingFilePolicy: String, CaseIterable, Identifiable {
    case ask, overwrite, skip, resume, rename
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: return String(localized: "Preguntar")
        case .overwrite: return String(localized: "Sobrescribir")
        case .skip: return String(localized: "Omitir")
        case .resume: return String(localized: "Reanudar si es más pequeño")
        case .rename: return String(localized: "Renombrar el nuevo")
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let defaults = UserDefaults.standard

    @Published var parallelTransfers: Int { didSet { defaults.set(parallelTransfers, forKey: "parallelTransfers") } }
    @Published var existingFilePolicy: ExistingFilePolicy { didSet { defaults.set(existingFilePolicy.rawValue, forKey: "existingFilePolicy") } }
    /// Editor para los archivos del servidor: "" = el del sistema, "orbita" = Órbita, otra cosa = ruta de una aplicación.
    @Published var editorChoice: String { didSet { defaults.set(editorChoice, forKey: "editorChoice") } }
    @Published var showHiddenFiles: Bool { didSet { defaults.set(showHiddenFiles, forKey: "showHiddenFiles") } }
    @Published var confirmDelete: Bool { didSet { defaults.set(confirmDelete, forKey: "confirmDelete") } }
    @Published var preserveModificationDates: Bool { didSet { defaults.set(preserveModificationDates, forKey: "preserveDates") } }
    @Published var uploadLimitKB: Int {
        didSet { defaults.set(uploadLimitKB, forKey: "uploadLimitKB"); applySpeedLimits() }
    }
    @Published var downloadLimitKB: Int {
        didSet { defaults.set(downloadLimitKB, forKey: "downloadLimitKB"); applySpeedLimits() }
    }
    @Published var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            applyAppearance()
        }
    }
    @Published var theme: AppTheme { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    @Published var hasSeenWelcome: Bool { didSet { defaults.set(hasSeenWelcome, forKey: "hasSeenWelcome") } }
    @Published var showMenuBar: Bool { didSet { defaults.set(showMenuBar, forKey: "showMenuBar") } }
    @Published var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: "launchAtLogin")
            do {
                if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { }
        }
    }

    // Horario de límites (1.3.0)
    @Published var scheduleEnabled: Bool { didSet { defaults.set(scheduleEnabled, forKey: "scheduleEnabled"); applySpeedLimits() } }
    @Published var scheduleStartHour: Int { didSet { defaults.set(scheduleStartHour, forKey: "scheduleStartHour"); applySpeedLimits() } }
    @Published var scheduleEndHour: Int { didSet { defaults.set(scheduleEndHour, forKey: "scheduleEndHour"); applySpeedLimits() } }
    @Published var scheduleUploadKB: Int { didSet { defaults.set(scheduleUploadKB, forKey: "scheduleUploadKB"); applySpeedLimits() } }
    @Published var scheduleDownloadKB: Int { didSet { defaults.set(scheduleDownloadKB, forKey: "scheduleDownloadKB"); applySpeedLimits() } }
    private var scheduleTimer: Timer?

    /// ¿Estamos dentro de la franja horaria con límites propios?
    var scheduleActiveNow: Bool {
        guard FeatureFlags.workflowTools, scheduleEnabled else { return false }
        let h = Calendar.current.component(.hour, from: Date())
        if scheduleStartHour == scheduleEndHour { return true }
        return scheduleStartHour < scheduleEndHour ? (h >= scheduleStartHour && h < scheduleEndHour)
                                                    : (h >= scheduleStartHour || h < scheduleEndHour)
    }

    func applySpeedLimits() {
        if scheduleActiveNow {
            SpeedLimits.shared.configure(uploadKB: scheduleUploadKB, downloadKB: scheduleDownloadKB)
        } else {
            SpeedLimits.shared.configure(uploadKB: uploadLimitKB, downloadKB: downloadLimitKB)
        }
    }

    /// Aplica claro/oscuro/automático a todas las ventanas (incluidos Ajustes y Ayuda).
    func applyAppearance() {
        NSApp?.appearance = appearance.nsAppearance
    }

    private init() {
        let n = defaults.integer(forKey: "parallelTransfers")
        parallelTransfers = n == 0 ? 2 : min(max(n, 1), 8)
        existingFilePolicy = ExistingFilePolicy(rawValue: defaults.string(forKey: "existingFilePolicy") ?? "") ?? .ask
        editorChoice = defaults.string(forKey: "editorChoice") ?? ""
        showHiddenFiles = defaults.bool(forKey: "showHiddenFiles")
        confirmDelete = defaults.object(forKey: "confirmDelete") as? Bool ?? true
        preserveModificationDates = defaults.object(forKey: "preserveDates") as? Bool ?? true
        appearance = AppAppearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .auto
        theme = AppTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .turquesa
        hasSeenWelcome = defaults.bool(forKey: "hasSeenWelcome")
        showMenuBar = defaults.object(forKey: "showMenuBar") as? Bool ?? true
        launchAtLogin = SMAppService.mainApp.status == .enabled
        uploadLimitKB = max(0, defaults.integer(forKey: "uploadLimitKB"))
        downloadLimitKB = max(0, defaults.integer(forKey: "downloadLimitKB"))
        scheduleEnabled = defaults.bool(forKey: "scheduleEnabled")
        scheduleStartHour = min(max(defaults.object(forKey: "scheduleStartHour") as? Int ?? 9, 0), 23)
        scheduleEndHour = min(max(defaults.object(forKey: "scheduleEndHour") as? Int ?? 18, 0), 23)
        scheduleUploadKB = max(0, defaults.integer(forKey: "scheduleUploadKB"))
        scheduleDownloadKB = max(0, defaults.integer(forKey: "scheduleDownloadKB"))
        applySpeedLimits()
        scheduleTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.applySpeedLimits() }
        }
    }
}

// MARK: - Claves de host conocidas (TOFU)

final class KnownHostsStore: @unchecked Sendable {
    static let shared = KnownHostsStore()

    private let lock = NSLock()
    private var entries: [String: String] = [:]
    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ZarpaFTP", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("known_hosts.json")
        if let data = try? Data(contentsOf: fileURL),
           let dict = try? JSONDecoder().decode([String: String].self, from: data) {
            entries = dict
        }
    }

    private func key(_ host: String, _ port: Int) -> String { "\(host.lowercased()):\(port)" }

    func storedKey(host: String, port: Int) -> String? {
        lock.lock(); defer { lock.unlock() }
        return entries[key(host, port)]
    }

    func trust(host: String, port: Int, openSSHKey: String) {
        lock.lock()
        entries[key(host, port)] = openSSHKey
        let snapshot = entries
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: fileURL, options: .atomic) }
    }

    func forget(_ id: String) {
        lock.lock()
        entries.removeValue(forKey: id)
        let snapshot = entries
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: fileURL, options: .atomic) }
    }

    var all: [(id: String, fingerprint: String)] {
        lock.lock(); defer { lock.unlock() }
        return entries.map { ($0.key, Self.fingerprint(of: $0.value)) }.sorted { $0.id < $1.id }
    }

    /// Huella SHA256 en el mismo formato que usa OpenSSH: "SHA256:abc..."
    static func fingerprint(of openSSHKey: String) -> String {
        let parts = openSSHKey.split(separator: " ")
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return openSSHKey }
        let digest = SHA256.hash(data: blob)
        let b64 = Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:" + b64
    }

    static func keyType(of openSSHKey: String) -> String {
        String(openSSHKey.split(separator: " ").first ?? "")
    }
}

// MARK: - Acceso a carpetas locales (sandbox)

/// En la App Store la app está en sandbox: solo puede leer carpetas que el usuario ha concedido.
/// Guardamos marcadores con ámbito de seguridad para no volver a preguntar.
@MainActor
final class AccessManager: ObservableObject {
    static let shared = AccessManager()

    @Published private(set) var grantedFolders: [URL] = []
    private var accessing: [URL] = []
    private let defaultsKey = "grantedFolderBookmarks"

    /// Carpeta personal real (dentro del sandbox, FileManager devuelve el contenedor).
    nonisolated static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    private init() { restore() }

    private func restore() {
        let stored = UserDefaults.standard.array(forKey: defaultsKey) as? [Data] ?? []
        var urls: [URL] = []
        for data in stored {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) {
                if url.startAccessingSecurityScopedResource() { accessing.append(url) }
                urls.append(url)
            }
        }
        grantedFolders = urls
    }

    private func persist() {
        let datas = grantedFolders.compactMap {
            try? $0.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        UserDefaults.standard.set(datas, forKey: defaultsKey)
    }

    /// Abre el selector de carpetas. Devuelve la carpeta concedida.
    @discardableResult
    func requestAccess(startingAt url: URL? = nil, message: String = String(localized: "Elige la carpeta a la que ZarpaFTP puede acceder")) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = url ?? Self.realHome
        panel.prompt = String(localized: "Conceder acceso")
        panel.message = message
        guard panel.runModal() == .OK, let chosen = panel.url else { return nil }
        if chosen.startAccessingSecurityScopedResource() { accessing.append(chosen) }
        grantedFolders.removeAll { $0.path == chosen.path }
        grantedFolders.append(chosen)
        persist()
        return chosen
    }

    func revoke(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
        accessing.removeAll { $0.path == url.path }
        grantedFolders.removeAll { $0.path == url.path }
        persist()
    }
}

// MARK: - Sistema de ficheros local

enum LocalFS {
    static func list(_ path: String) throws -> [FileItem] {
        let fm = FileManager.default
        let names = try fm.contentsOfDirectory(atPath: path)
        var items: [FileItem] = []
        items.reserveCapacity(names.count)
        for name in names {
            let full = (path as NSString).appendingPathComponent(name)
            var st = stat()
            guard lstat(full, &st) == 0 else { continue }
            let mode = UInt32(st.st_mode)
            let isLink = mode & 0o170000 == 0o120000
            var isDir = mode & 0o170000 == 0o040000
            var size = Int64(st.st_size)
            var mtime = st.st_mtimespec
            if isLink {
                var target = stat()
                if stat(full, &target) == 0 {
                    isDir = UInt32(target.st_mode) & 0o170000 == 0o040000
                    size = Int64(target.st_size)
                    mtime = target.st_mtimespec
                }
            }
            items.append(FileItem(name: name,
                                  path: full,
                                  isDirectory: isDir,
                                  isSymlink: isLink,
                                  size: isDir ? 0 : size,
                                  modified: Date(timeIntervalSince1970: TimeInterval(mtime.tv_sec)),
                                  permissions: Format.permissionString(mode)))
        }
        return items
    }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    static func size(of url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return (attrs[.size] as? NSNumber)?.int64Value
    }

    /// "nombre (2).ext" hasta encontrar uno libre.
    static func uniqueURL(for url: URL) -> URL {
        var candidate = url
        var n = 2
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        while exists(candidate) {
            let name = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            n += 1
        }
        return candidate
    }
}

// MARK: - Iconos de archivo (los de Finder, cacheados por extensión)

@MainActor
enum FileIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for item: FileItem) -> NSImage {
        let key = item.isDirectory ? "/dir" : item.fileExtension
        if let cached = cache[key] { return cached }
        let image: NSImage
        if item.isDirectory {
            image = NSWorkspace.shared.icon(for: .folder)
        } else if let type = UTType(filenameExtension: item.fileExtension) {
            image = NSWorkspace.shared.icon(for: type)
        } else {
            image = NSWorkspace.shared.icon(for: .data)
        }
        image.size = NSSize(width: 16, height: 16)
        cache[key] = image
        return image
    }
}

// MARK: - Estado de arrastrar y soltar entre paneles

enum DragState {
    static var localURLs: [URL] = []
    static var remoteItems: [FileItem] = []
    static let localType = "es.davidvazguijarro.zarpaftp.local-items"
    static let remoteType = "es.davidvazguijarro.zarpaftp.remote-items"

    static func clear() {
        localURLs = []
        remoteItems = []
    }
}


// MARK: - Editor para archivos remotos

enum EditorApps {
    static let orbitaBundleID = "es.davidvazguijarro.orbita"

    /// Órbita, si está instalada en este Mac.
    static var orbita: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: orbitaBundleID) }

    /// Aplicación elegida en Ajustes (nil = la predeterminada del sistema para ese tipo de archivo).
    @MainActor static func preferredAppURL() -> URL? {
        let choice = AppSettings.shared.editorChoice
        if choice.isEmpty { return nil }
        if choice == "orbita" { return orbita }   // si ya no está instalada, se usa la del sistema
        let url = URL(fileURLWithPath: choice)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
