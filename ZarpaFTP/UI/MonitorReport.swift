import SwiftUI
import AppKit

/// Informe PDF con el estado de las webs vigiladas.
enum MonitorReport {
    @MainActor
    static func export(title: String, sites: [MonitoredSite]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let df = DateFormatter(); df.dateFormat = "yyyy-MM"
        panel.nameFieldStringValue = "Informe \(df.string(from: Date())).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let view = ReportPage(title: title, sites: sites).frame(width: 595)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: 595, height: nil)
        renderer.render { size, draw in
            var box = CGRect(x: 0, y: 0, width: max(size.width, 595), height: max(size.height, 842))
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil)
            ctx.translateBy(x: 0, y: box.height - size.height)
            draw(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

private struct ReportPage: View {
    let title: String
    let sites: [MonitoredSite]
    private var monitor: MonitorManager { MonitorManager.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 22, weight: .bold))
                Text(Format.dateFormatter.string(from: Date())).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Divider()
            ForEach(sites) { site in
                let st = monitor.state(of: site.id)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(site.displayName).font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text(st.state == .up ? String(localized: "Funcionando") : (st.state == .down ? String(localized: "Caída") : String(localized: "Sin comprobar")))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(st.state == .up ? Color.green : (st.state == .down ? .red : .secondary))
                    }
                    Text(site.url).font(.system(size: 10)).foregroundStyle(.secondary)
                    HStack(spacing: 18) {
                        stat(String(localized: "Disponibilidad"), st.uptime.map { String(format: "%.2f %%", $0 * 100) } ?? "—")
                        stat(String(localized: "Respuesta media"), avg(st).map { "\($0) ms" } ?? "—")
                        stat(String(localized: "Certificado SSL"), st.sslExpiry.map { Format.dateFormatter.string(from: $0) } ?? "—")
                        stat(String(localized: "Dominio"), st.domainExpiry.map { Format.dateFormatter.string(from: $0) } ?? "—")
                    }
                    ForEach(monitor.extras[site.id] ?? [], id: \.self) { issue in
                        Text("• " + issue).font(.system(size: 10)).foregroundStyle(.orange)
                    }
                }
                .padding(.bottom, 6)
                Divider()
            }
            Text(String(localized: "Datos de las últimas comprobaciones guardadas en este Mac."))
                .font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .padding(32)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private func avg(_ st: MonitorStatus) -> Int? {
        let ok = st.samples.filter { $0.ok }.map { $0.ms }
        return ok.isEmpty ? nil : ok.reduce(0, +) / ok.count
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 11, weight: .medium))
        }
    }
}
