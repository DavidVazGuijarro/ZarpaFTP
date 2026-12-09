import SwiftUI

/// Terminal sencilla: ejecuta un comando cada vez por SSH en la carpeta actual del servidor.
struct TerminalSheet: View {
    @ObservedObject var session: ConnectionSession
    @Environment(\.dismiss) private var dismiss
    @State private var command = ""
    @State private var output = ""
    @State private var running = false
    @State private var history: [String] = []
    @State private var historyIndex = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Terminal SSH").font(.headline)
            Text(String(localized: "Los comandos se ejecutan en \(session.remote.path). Cada uno es independiente: no hay sesión interactiva."))
                .font(.caption).foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    Text(output.isEmpty ? " " : output)
                        .font(.system(.callout, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled).padding(8)
                    Color.clear.frame(height: 1).id("end")
                }
                .background(Color(nsColor: .textBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .onChange(of: output) { _, _ in proxy.scrollTo("end") }
            }
            HStack {
                Text("$").font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                TextField("", text: $command, prompt: Text("ls -la"))
                    .textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                    .onSubmit { run() }
                    .onKeyPress(.upArrow) { recall(-1); return .handled }
                    .onKeyPress(.downArrow) { recall(1); return .handled }
                if running { ProgressView().controlSize(.small) }
                Button("Ejecutar") { run() }.keyboardShortcut(.defaultAction).disabled(running || command.isEmpty)
            }
            HStack {
                Button("Limpiar") { output = "" }
                Spacer()
                Button("Cerrar") { dismiss() }
            }
        }
        .padding(18)
        .frame(width: 720, height: 520)
    }

    private func recall(_ step: Int) {
        guard !history.isEmpty else { return }
        historyIndex = min(max(historyIndex + step, 0), history.count)
        command = historyIndex < history.count ? history[historyIndex] : ""
    }

    private func run() {
        let cmd = command.trimmingCharacters(in: .whitespaces)
        guard !cmd.isEmpty, !running, let make = session.makeClient else { return }
        history.append(cmd); historyIndex = history.count; command = ""
        output += "$ \(cmd)\n"; running = true
        let path = session.remote.path
        Task {
            let client = make()
            do {
                _ = try await client.connect()
                guard let sftp = client as? SFTPRemoteClient else {
                    output += String(localized: "La terminal solo funciona con SFTP (SSH).") + "\n"
                    await client.disconnect(); running = false; return
                }
                let out = try await sftp.runCommandText("cd \(BackupEngine.shellQuote(path)) && (\(cmd)) 2>&1; echo \"[exit $?]\"")
                output += out.hasSuffix("\n") ? out : out + "\n"
            } catch {
                output += ZarpaFTPError.describe(error) + "\n"
            }
            await client.disconnect()
            running = false
        }
    }
}
