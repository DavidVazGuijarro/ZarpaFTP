import SwiftUI
import AppKit

// MARK: - Combinación de teclas

/// Una combinación de teclas (tecla + modificadores) que se puede guardar y mostrar.
struct Shortcut: Codable, Hashable {
    /// Tecla en forma de texto: un carácter («k»), un nombre («return», «delete», «deleteForward», «escape», «space», «tab», «up»…) o «f1»…«f12».
    var key: String
    var command = false
    var option = false
    var control = false
    var shift = false

    var isFunctionKey: Bool { key.count >= 2 && key.hasPrefix("f") && Int(key.dropFirst()) != nil }
    var isSingleCharacter: Bool { key.count == 1 }

    var keyEquivalent: KeyEquivalent? {
        switch key {
        case "return": return .return
        case "delete": return .delete
        case "deleteForward": return .deleteForward
        case "escape": return .escape
        case "space": return .space
        case "tab": return .tab
        case "up": return .upArrow
        case "down": return .downArrow
        case "left": return .leftArrow
        case "right": return .rightArrow
        default:
            if isFunctionKey, let n = Int(key.dropFirst()), (1...12).contains(n), let u = UnicodeScalar(0xF703 + n) {
                return KeyEquivalent(Character(u))
            }
            if let c = key.first, key.count == 1 { return KeyEquivalent(c) }
            return nil
        }
    }

    var eventModifiers: EventModifiers {
        var m: EventModifiers = []
        if command { m.insert(.command) }
        if option { m.insert(.option) }
        if control { m.insert(.control) }
        if shift { m.insert(.shift) }
        return m
    }

    /// Texto para mostrar, por ejemplo «⌘⌥D».
    var display: String {
        var s = ""
        if control { s += "⌃" }
        if option { s += "⌥" }
        if shift { s += "⇧" }
        if command { s += "⌘" }
        switch key {
        case "return": s += "↩"
        case "delete": s += "⌫"
        case "deleteForward": s += "⌦"
        case "escape": s += "⎋"
        case "space": s += "␣"
        case "tab": s += "⇥"
        case "up": s += "↑"
        case "down": s += "↓"
        case "left": s += "←"
        case "right": s += "→"
        default: s += isFunctionKey ? key.uppercased() : key.uppercased()
        }
        return s
    }

    /// Combinación pulsada en una vista (para los atajos de los paneles).
    static func from(_ press: KeyPress) -> Shortcut? {
        let scalar = press.characters.unicodeScalars.first?.value ?? 0
        let token: String
        if (0xF704...0xF70F).contains(scalar) {
            token = "f\(Int(scalar) - 0xF703)"
        } else {
            switch press.key {
            case .return: token = "return"
            case .delete: token = "delete"
            case .deleteForward: token = "deleteForward"
            case .escape: token = "escape"
            case .space: token = "space"
            case .tab: token = "tab"
            case .upArrow: token = "up"
            case .downArrow: token = "down"
            case .leftArrow: token = "left"
            case .rightArrow: token = "right"
            default:
                guard press.characters.count == 1 else { return nil }
                token = press.characters.lowercased()
            }
        }
        return Shortcut(key: token,
                        command: press.modifiers.contains(.command), option: press.modifiers.contains(.option),
                        control: press.modifiers.contains(.control), shift: press.modifiers.contains(.shift))
    }

    /// Combinación pulsada, leída de un evento de teclado (para grabar un atajo nuevo).
    static func from(_ event: NSEvent) -> Shortcut? {
        let token: String
        switch event.keyCode {
        case 36, 76: token = "return"
        case 51: token = "delete"
        case 117: token = "deleteForward"
        case 53: token = "escape"
        case 49: token = "space"
        case 48: token = "tab"
        case 126: token = "up"
        case 125: token = "down"
        case 123: token = "left"
        case 124: token = "right"
        default:
            guard let chars = event.charactersIgnoringModifiers, let scalar = chars.unicodeScalars.first else { return nil }
            if (0xF704...0xF70F).contains(scalar.value) { token = "f\(Int(scalar.value) - 0xF703)" }
            else { token = String(chars.prefix(1)).lowercased() }
        }
        let f = event.modifierFlags
        return Shortcut(key: token, command: f.contains(.command), option: f.contains(.option),
                        control: f.contains(.control), shift: f.contains(.shift))
    }
}

// MARK: - Acciones

enum ShortcutAction: String, CaseIterable, Identifiable {
    // Paneles de archivos
    case parentFolder, deleteSelection, deleteSelectionAlt, rename, editRemote, reloadPane, openOrTransfer, preview
    // Menús
    case siteManager, disconnect, upload, download, sync, refreshAll, search, newTab, watch, deploy, terminal, backups, monitor, help

    var id: String { rawValue }

    /// Acciones que se atienden al pulsar una tecla en los paneles (el resto son atajos de menú).
    var isPane: Bool {
        switch self {
        case .parentFolder, .deleteSelection, .deleteSelectionAlt, .rename, .editRemote, .reloadPane, .openOrTransfer, .preview: return true
        default: return false
        }
    }

    /// Solo se ofrece si la función existe en esta versión.
    var isAvailable: Bool {
        switch self {
        case .backups, .monitor: return FeatureFlags.proTools
        case .search, .newTab, .watch: return FeatureFlags.workflowTools
        case .deploy, .terminal: return FeatureFlags.deployTools
        default: return true
        }
    }

    var title: String {
        switch self {
        case .parentFolder: return String(localized: "Subir a la carpeta anterior")
        case .deleteSelection: return String(localized: "Eliminar selección")
        case .deleteSelectionAlt: return String(localized: "Eliminar selección (alternativa)")
        case .rename: return String(localized: "Renombrar")
        case .editRemote: return String(localized: "Editar archivo remoto")
        case .reloadPane: return String(localized: "Recargar panel")
        case .openOrTransfer: return String(localized: "Abrir o transferir selección")
        case .preview: return String(localized: "Vista previa")
        case .siteManager: return String(localized: "Gestor de sitios…")
        case .disconnect: return String(localized: "Desconectar")
        case .upload: return String(localized: "Subir seleccionados")
        case .download: return String(localized: "Descargar seleccionados")
        case .sync: return String(localized: "Sincronizar carpetas…")
        case .refreshAll: return String(localized: "Actualizar")
        case .search: return String(localized: "Buscar en el servidor…")
        case .newTab: return String(localized: "Nueva pestaña")
        case .watch: return String(localized: "Carpetas vigiladas…")
        case .deploy: return String(localized: "Despliegues…")
        case .terminal: return String(localized: "Terminal SSH…")
        case .backups: return String(localized: "Copias de seguridad…")
        case .monitor: return String(localized: "Monitor de webs…")
        case .help: return String(localized: "Ayuda de ZarpaFTP")
        }
    }

    var defaultShortcut: Shortcut {
        switch self {
        case .parentFolder: return Shortcut(key: "delete")
        case .deleteSelection: return Shortcut(key: "delete", command: true)
        case .deleteSelectionAlt: return Shortcut(key: "deleteForward")
        case .rename: return Shortcut(key: "f2")
        case .editRemote: return Shortcut(key: "f4")
        case .reloadPane: return Shortcut(key: "f5")
        case .openOrTransfer: return Shortcut(key: "return")
        case .preview: return Shortcut(key: "space")
        case .siteManager: return Shortcut(key: "k", command: true)
        case .disconnect: return Shortcut(key: "d", command: true, option: true)
        case .upload: return Shortcut(key: "u", command: true)
        case .download: return Shortcut(key: "d", command: true)
        case .sync: return Shortcut(key: "s", command: true, option: true)
        case .refreshAll: return Shortcut(key: "r", command: true)
        case .search: return Shortcut(key: "f", command: true, option: true)
        case .newTab: return Shortcut(key: "t", command: true)
        case .watch: return Shortcut(key: "w", command: true, option: true)
        case .deploy: return Shortcut(key: "p", command: true, option: true)
        case .terminal: return Shortcut(key: "t", command: true, option: true)
        case .backups: return Shortcut(key: "b", command: true, option: true)
        case .monitor: return Shortcut(key: "m", command: true, option: true)
        case .help: return Shortcut(key: "?", command: true)
        }
    }
}

// MARK: - Almacén (se guarda en UserDefaults)

@MainActor
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore()

    private struct Saved: Codable {
        var overrides: [String: Shortcut] = [:]
        var disabled: [String] = []
    }

    @Published private var saved = Saved()
    private let defaultsKey = "zarpaftp.shortcuts.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(Saved.self, from: data) { saved = decoded }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: defaultsKey) }
    }

    func binding(for action: ShortcutAction) -> Shortcut? {
        if saved.disabled.contains(action.rawValue) { return nil }
        return saved.overrides[action.rawValue] ?? action.defaultShortcut
    }

    func isCustomized(_ action: ShortcutAction) -> Bool {
        saved.overrides[action.rawValue] != nil || saved.disabled.contains(action.rawValue)
    }

    /// Acción de panel que corresponde a la combinación pulsada.
    func paneAction(for shortcut: Shortcut) -> ShortcutAction? {
        ShortcutAction.allCases.first { $0.isPane && $0.isAvailable && binding(for: $0) == shortcut }
    }

    /// Otra acción que ya usa esa combinación.
    func conflict(for shortcut: Shortcut, excluding action: ShortcutAction) -> ShortcutAction? {
        ShortcutAction.allCases.first { $0 != action && $0.isAvailable && binding(for: $0) == shortcut }
    }

    func set(_ shortcut: Shortcut, for action: ShortcutAction) {
        saved.disabled.removeAll { $0 == action.rawValue }
        if shortcut == action.defaultShortcut { saved.overrides.removeValue(forKey: action.rawValue) }
        else { saved.overrides[action.rawValue] = shortcut }
        persist()
    }

    func clear(_ action: ShortcutAction) {
        saved.overrides.removeValue(forKey: action.rawValue)
        if !saved.disabled.contains(action.rawValue) { saved.disabled.append(action.rawValue) }
        persist()
    }

    func reset(_ action: ShortcutAction) {
        saved.overrides.removeValue(forKey: action.rawValue)
        saved.disabled.removeAll { $0 == action.rawValue }
        persist()
    }

    func resetAll() {
        saved = Saved()
        persist()
    }
}

// MARK: - Atajos de menú dinámicos

private struct ActionShortcutModifier: ViewModifier {
    @ObservedObject private var store = ShortcutStore.shared
    let action: ShortcutAction

    func body(content: Content) -> some View {
        if let s = store.binding(for: action), let key = s.keyEquivalent {
            content.keyboardShortcut(key, modifiers: s.eventModifiers)
        } else {
            content
        }
    }
}

extension View {
    /// Aplica el atajo de teclado que el usuario tenga configurado para esta acción.
    func shortcut(_ action: ShortcutAction) -> some View { modifier(ActionShortcutModifier(action: action)) }
}
