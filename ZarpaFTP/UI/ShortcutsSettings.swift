import SwiftUI
import AppKit

/// Pestaña «Atajos» de Ajustes: lista de acciones con su combinación, que se puede cambiar, quitar o restaurar.
struct ShortcutsSettingsView: View {
    @ObservedObject private var store = ShortcutStore.shared
    @State private var message: String?

    private var paneActions: [ShortcutAction] { ShortcutAction.allCases.filter { $0.isPane && $0.isAvailable } }
    private var menuActions: [ShortcutAction] { ShortcutAction.allCases.filter { !$0.isPane && $0.isAvailable } }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Paneles de archivos") {
                    ForEach(paneActions) { ShortcutRow(action: $0, store: store, message: $message) }
                }
                Section("Menús") {
                    ForEach(menuActions) { ShortcutRow(action: $0, store: store, message: $message) }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Text(message ?? String(localized: "Haz clic en un atajo y pulsa la nueva combinación. Esc cancela."))
                    .font(.caption)
                    .foregroundStyle(message == nil ? Color.secondary : Color.red)
                    .lineLimit(2)
                Spacer()
                Button("Restaurar todos los atajos") { store.resetAll(); message = nil }
            }
            .padding(10)
        }
    }
}

private struct ShortcutRow: View {
    let action: ShortcutAction
    @ObservedObject var store: ShortcutStore
    @Binding var message: String?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            Text(action.title)
            Spacer()
            Button {
                recording ? stopRecording() : startRecording()
            } label: {
                Text(recording ? String(localized: "Pulsa una combinación…")
                     : (store.binding(for: action)?.display ?? String(localized: "Sin atajo")))
                    .monospaced()
                    .frame(minWidth: 130)
            }
            .buttonStyle(.bordered)
            .tint(recording ? Color.accentColor : nil)

            Button { store.clear(action); message = nil } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless)
                .help("Quitar atajo")
                .disabled(store.binding(for: action) == nil)
            Button { store.reset(action); message = nil } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.borderless)
                .help("Restaurar el atajo original")
                .disabled(!store.isCustomized(action))
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        message = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) {
        guard let shortcut = Shortcut.from(event) else { return }
        if shortcut.key == "escape", !shortcut.command, !shortcut.option, !shortcut.control { stopRecording(); return }
        // Las letras solas escribirían texto: hace falta ⌘, ⌥ o ⌃.
        if shortcut.isSingleCharacter, !shortcut.command, !shortcut.option, !shortcut.control {
            message = String(localized: "Con las letras usa ⌘, ⌥ o ⌃.")
            return
        }
        if shortcut.command, !shortcut.option, !shortcut.control,
           ["c", "v", "x", "a", "z", "q", "w", "h", "m", ","].contains(shortcut.key) {
            message = String(localized: "Esa combinación la reserva macOS.")
            return
        }
        if let other = store.conflict(for: shortcut, excluding: action) {
            message = String(localized: "Ya la usa «\(other.title)».")
            return
        }
        store.set(shortcut, for: action)
        message = nil
        stopRecording()
    }
}
