import SwiftUI

struct TransferPanelView: View {
    @ObservedObject var queue: TransferQueue
    @ObservedObject var editor: RemoteEditor
    /// Por defecto las completadas no se listan (solo cuentan en el resumen): con cientos de archivos el panel sería enorme.
    @State private var showDone = false
    private let maxQueuedShown = 6

    private var doneCount: Int { queue.jobs.filter { $0.state == .done }.count }
    private var failedCount: Int { queue.jobs.filter { if case .failed = $0.state { return true } else { return false } }.count }

    /// Lo que se lista: lo que se está haciendo, los errores y las primeras en cola.
    private var visibleJobs: [TransferJob] {
        var queued = 0
        return queue.jobs.filter { job in
            switch job.state {
            case .done: return showDone
            case .queued:
                queued += 1
                return queued <= maxQueuedShown
            default: return true
            }
        }
    }

    private var hiddenQueued: Int {
        max(0, queue.jobs.filter { $0.state == .queued }.count - maxQueuedShown)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label("Transferencias", systemImage: "arrow.up.arrow.down.circle")
                    .font(.headline)
                if queue.isPlanning {
                    ProgressView().controlSize(.small)
                    Text("Preparando…").font(.caption).foregroundStyle(.secondary)
                } else if queue.activeCount > 0 {
                    Text("\(queue.activeCount) pendientes").font(.caption).foregroundStyle(.secondary)
                }
                if doneCount > 0 {
                    Text("\(doneCount) completadas").font(.caption).foregroundStyle(.green)
                }
                if failedCount > 0 {
                    Text("\(failedCount) con error").font(.caption).foregroundStyle(.red)
                }
                Spacer()
                if doneCount > 0 {
                    Toggle("Ver completadas", isOn: $showDone)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                }
                if queue.jobs.contains(where: { if case .failed = $0.state { return true } else { return false } }) {
                    Button("Reintentar fallidas") { queue.retryFailed() }
                }
                Button("Cancelar todo") { queue.cancelAll() }
                    .disabled(queue.activeCount == 0)
                Button("Limpiar") { queue.clearFinished() }
                    .disabled(!queue.jobs.contains { $0.state.isClearable })
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            if !queue.resumable.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.accentColor)
                    Text("Quedaron \(queue.resumable.count) transferencias a medias con este servidor.")
                        .font(.callout)
                    Spacer()
                    Button("Reanudar") { queue.resumePending() }
                    Button("Descartar") { queue.discardPending() }
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.08))
                Divider()
            }
            if !editor.sessions.isEmpty {
                EditSessionsView(editor: editor)
            }
            if queue.jobs.isEmpty {
                Text("Arrastra archivos entre los paneles, o usa Subir / Descargar.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(visibleJobs) { job in
                        TransferRow(job: job, queue: queue)
                    }
                    if hiddenQueued > 0 {
                        Text("+\(hiddenQueued) más en cola")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.plain)
                .environment(\.defaultMinListRowHeight, 22)
            }
        }
        .sheet(item: $queue.pendingConflict) { request in
            ConflictSheet(request: request)
        }
    }
}

private struct TransferRow: View {
    @ObservedObject var job: TransferJob
    let queue: TransferQueue

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: job.direction == .upload ? "arrow.up.circle" : "arrow.down.circle")
                .foregroundStyle(job.direction == .upload ? Color.blue : Color.green)
            Text(job.name)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(minWidth: 160, alignment: .leading)
                .help(job.remotePath)
            Spacer(minLength: 8)
            statusView
            actionButton
        }
        .padding(.vertical, 0)
    }

    @ViewBuilder
    private var statusView: some View {
        switch job.state {
        case .queued:
            Text("En cola").font(.caption).foregroundStyle(.secondary)
        case .running:
            VStack(alignment: .trailing, spacing: 2) {
                ProgressView(value: job.fraction).frame(width: 160)
                Text("\(Format.bytes(job.transferred)) de \(Format.bytes(job.total))  \(Format.speed(job.speed))")
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
        case .done:
            Label(Format.bytes(job.total), systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        case .cancelled:
            Text("Cancelada").font(.caption).foregroundStyle(.secondary)
        case .skipped(let reason):
            Text(reason).font(.caption).foregroundStyle(.secondary)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.red).lineLimit(1).truncationMode(.tail).frame(maxWidth: 360, alignment: .trailing).help(message)
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        switch job.state {
        case .queued, .running:
            Button { queue.cancel(job) } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless)
                .help("Cancelar")
        case .failed, .cancelled:
            Button { queue.retry(job) } label: { Image(systemName: "arrow.clockwise.circle") }
                .buttonStyle(.borderless)
                .help("Reintentar")
        default:
            EmptyView()
        }
    }
}

// MARK: - Archivo existente

struct ConflictSheet: View {
    let request: ConflictRequest
    @State private var applyToAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("El archivo ya existe", systemImage: "doc.on.doc")
                .font(.headline)
            Text("«\(request.fileName)» ya existe en el destino.")
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text("En tu Mac").foregroundStyle(.secondary)
                    Text(Format.bytes(request.localSize))
                }
                GridRow {
                    Text("En el servidor").foregroundStyle(.secondary)
                    Text(Format.bytes(request.remoteSize))
                }
            }
            Toggle("Aplicar a todos los archivos de esta tanda", isOn: $applyToAll)
            HStack {
                Button("Omitir") { request.resolve(.skip, applyToAll) }
                Button("Renombrar") { request.resolve(.rename, applyToAll) }
                Button("Reanudar") { request.resolve(.resume, applyToAll) }
                    .help("Continúa desde donde se quedó si el destino es más pequeño")
                Spacer()
                Button("Sobrescribir") { request.resolve(.overwrite, applyToAll) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .interactiveDismissDisabled()
        .onDisappear { request.resolve(.skip, false) }
    }
}
