import SwiftUI

/// Diálogo para cambiar los permisos Unix (chmod) de archivos del servidor.
struct PermissionsSheet: View {
    let request: PermissionsRequest
    let onApply: (UInt32, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mode: UInt32
    @State private var recursive = false

    init(request: PermissionsRequest, onApply: @escaping (UInt32, Bool) -> Void) {
        self.request = request
        self.onApply = onApply
        let isDir = request.items.first?.isDirectory == true
        _mode = State(initialValue: request.items.first?.permissionBits ?? (isDir ? 0o755 : 0o644))
    }

    private var hasDirectory: Bool { request.items.contains { $0.isDirectory } }

    private var title: String {
        request.items.count == 1
            ? String(localized: "Permisos de «\(request.items[0].name)»")
            : String(localized: "Permisos de \(request.items.count) elementos")
    }

    private var octalBinding: Binding<String> {
        Binding(
            get: { String(format: "%03o", mode & 0o777) },
            set: { text in
                if let value = UInt32(text, radix: 8), value <= 0o777 { mode = value }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 8) {
                GridRow {
                    Text("")
                    Text("Leer").font(.caption).foregroundStyle(.secondary)
                    Text("Escribir").font(.caption).foregroundStyle(.secondary)
                    Text("Ejecutar").font(.caption).foregroundStyle(.secondary)
                }
                row("Propietario", shift: 6)
                row("Grupo", shift: 3)
                row("Otros", shift: 0)
            }

            HStack(spacing: 8) {
                Text("Valor octal")
                TextField("", text: octalBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 60)
                Text(Format.permissionString(mode))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if hasDirectory {
                Toggle("Aplicar también a todo el contenido de las carpetas", isOn: $recursive)
                if recursive {
                    Label("Se aplicarán los mismos permisos a los archivos y subcarpetas.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aplicar") {
                    onApply(mode & 0o777, recursive)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func row(_ title: LocalizedStringKey, shift: UInt32) -> some View {
        GridRow {
            Text(title)
            ForEach([2, 1, 0] as [UInt32], id: \.self) { offset in
                Toggle("", isOn: bit(1 << (shift + offset)))
                    .labelsHidden()
            }
        }
    }

    private func bit(_ mask: UInt32) -> Binding<Bool> {
        Binding(get: { mode & mask != 0 },
                set: { on in if on { mode |= mask } else { mode &= ~mask } })
    }
}
