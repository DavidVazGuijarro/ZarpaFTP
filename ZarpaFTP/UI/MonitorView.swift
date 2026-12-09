import SwiftUI

// MARK: - Utilidades visuales

private func stateColor(_ s: SiteState) -> Color {
    switch s { case .up: return .green; case .down: return .red; case .unknown: return .gray }
}

private func daysText(_ d: Int?) -> String {
    guard let d else { return "—" }
    if d < 0 { return String(localized: "Caducado") }
    if d == 0 { return String(localized: "Hoy") }
    return String(localized: "\(d) días")
}

private func daysColor(_ d: Int?, warn: Int) -> Color {
    guard let d else { return .secondary }
    if d <= 7 { return .red }
    if d <= warn { return .orange }
    return .primary
}

struct StatusDot: View {
    let state: SiteState
    var body: some View { Circle().fill(stateColor(state)).frame(width: 9, height: 9) }
}

// MARK: - Ventana del monitor

struct MonitorView: View {
    @ObservedObject private var monitor = MonitorManager.shared
    @EnvironmentObject private var settings: AppSettings
    @State private var selection: UUID?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(monitor.sites) { site in
                    let st = monitor.state(of: site.id)
                    HStack(spacing: 8) {
                        StatusDot(state: site.paused ? .unknown : st.state)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(site.displayName).lineLimit(1)
                            Text(site.paused ? String(localized: "En pausa") : (st.responseMs.map { "\($0) ms" } ?? String(localized: "Sin comprobar")))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(site.id)
                    .contextMenu {
                        Button("Comprobar ahora") { Task { await monitor.check(site) } }
                        Button("Eliminar", role: .destructive) {
                            if selection == site.id { selection = nil }
                            monitor.remove(site)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
            .overlay {
                if monitor.sites.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform.path.ecg").font(.system(size: 34)).foregroundStyle(.secondary)
                        Text("Aún no vigilas ninguna web").font(.headline)
                        Text("Añade una con el botón +").foregroundStyle(.secondary).font(.callout)
                    }
                }
            }
            .toolbar {
                ToolbarItemGroup {
                    Button { monitor.checkAll() } label: { Label("Comprobar todo", systemImage: "arrow.clockwise") }
                        .help("Comprobar todo")
                    if FeatureFlags.integrationTools {
                        Button { MonitorReport.export(title: String(localized: "Informe de las webs"), sites: monitor.sites) } label: { Label("Informe PDF", systemImage: "doc.richtext") }
                            .help("Informe PDF")
                    }
                    Button {
                        var s = MonitoredSite()
                        s.name = String(localized: "Nueva web")
                        monitor.add(s)
                        selection = s.id
                    } label: { Label("Añadir web", systemImage: "plus") }
                        .help("Añadir web")
                }
            }
        } detail: {
            if let id = selection, monitor.sites.contains(where: { $0.id == id }) {
                MonitorDetail(siteID: id).id(id)
            } else {
                Text("Elige una web o añade una nueva").foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 820, minHeight: 540)
        .tint(settings.theme.color)
        .onAppear {
            monitor.start()
            if selection == nil { selection = monitor.sites.first?.id }
        }
    }
}

private struct MonitorDetail: View {
    let siteID: UUID
    @ObservedObject private var monitor = MonitorManager.shared

    private var binding: Binding<MonitoredSite> {
        Binding(get: { monitor.sites.first { $0.id == siteID } ?? MonitoredSite() },
                set: { new in
                    if let i = monitor.sites.firstIndex(where: { $0.id == siteID }) { monitor.sites[i] = new }
                })
    }

    var body: some View {
        let b = binding
        let site = b.wrappedValue
        let st = monitor.state(of: siteID)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Estado
                HStack(spacing: 12) {
                    StatusDot(state: site.paused ? .unknown : st.state)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(site.paused ? String(localized: "En pausa") : stateTitle(st.state)).font(.title2.bold())
                        if let err = st.error, st.state == .down { Text(err).foregroundStyle(.red).font(.callout) }
                        else if st.state != .unknown {
                            Text(String(localized: "Desde \(Format.dateFormatter.string(from: st.since))")).foregroundStyle(.secondary).font(.callout)
                        }
                    }
                    Spacer()
                    if monitor.checking.contains(siteID) { ProgressView().controlSize(.small) }
                    Button { Task { await monitor.check(site) } } label: { Label("Comprobar ahora", systemImage: "arrow.clockwise") }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    card("Respuesta", st.responseMs.map { "\($0) ms" } ?? "—", symbol: "bolt.fill", color: .primary)
                    card("Código HTTP", st.httpCode.map { "\($0)" } ?? "—", symbol: "number", color: .primary)
                    card("Disponibilidad", st.uptime.map { String(format: "%.1f %%", $0 * 100) } ?? "—", symbol: "chart.bar.fill", color: .primary)
                    let ssl = MonitorManager.daysLeft(st.sslExpiry)
                    card("Certificado SSL", site.checkSSL && site.isHTTPS ? daysText(ssl) : String(localized: "No vigilado"),
                         symbol: "lock.fill", color: daysColor(ssl, warn: 14),
                         detail: st.sslExpiry.map { Format.dateFormatter.string(from: $0) })
                    let dom = MonitorManager.daysLeft(st.domainExpiry)
                    card("Dominio", site.checkDomain ? (st.domainExpiry == nil ? (st.domainNote ?? "—") : daysText(dom)) : String(localized: "No vigilado"),
                         symbol: "globe", color: daysColor(dom, warn: 30),
                         detail: st.domainExpiry.map { Format.dateFormatter.string(from: $0) })
                }

                if let issues = monitor.extras[siteID], !issues.isEmpty {
                    GroupBox("Avisos del servidor") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(issues, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                }

                // Gráfica sencilla de las últimas comprobaciones
                GroupBox("Últimas comprobaciones") {
                    if st.samples.isEmpty {
                        Text("Todavía no hay datos.").foregroundStyle(.secondary).padding(8)
                    } else {
                        let recent = Array(st.samples.suffix(80))
                        let maxMs = max(recent.map { $0.ms }.max() ?? 1, 1)
                        HStack(alignment: .bottom, spacing: 2) {
                            ForEach(Array(recent.enumerated()), id: \.offset) { _, s in
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(s.ok ? Color.green : Color.red)
                                    .frame(width: 5, height: s.ok ? max(4, CGFloat(s.ms) / CGFloat(maxMs) * 54) : 54)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(height: 56, alignment: .bottom)
                        .padding(8)
                    }
                }

                GroupBox("Ajustes de esta web") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Nombre", text: b.name)
                        TextField("Dirección web", text: b.url, prompt: Text("https://ejemplo.com"))
                            .onSubmit { monitor.upsert(binding.wrappedValue) }
                        Picker("Comprobar", selection: b.intervalMinutes) {
                            Text("Cada minuto").tag(1)
                            Text("Cada 5 minutos").tag(5)
                            Text("Cada 15 minutos").tag(15)
                            Text("Cada 30 minutos").tag(30)
                            Text("Cada hora").tag(60)
                        }
                        TextField("Texto que debe aparecer (opcional)", text: b.keyword)
                        Toggle("Vigilar el certificado SSL", isOn: b.checkSSL)
                        Toggle("Vigilar la caducidad del dominio", isOn: b.checkDomain)
                        if site.checkDomain {
                            TextField("Dominio", text: b.domainOverride, prompt: Text(site.registrableDomain ?? "ejemplo.com"))
                        }
                        if FeatureFlags.integrationTools {
                            TextField("Puertos a comprobar (opcional)", text: b.ports, prompt: Text("22, 25, 3306"))
                            Toggle("Comprobar correo del dominio (MX, SPF y DMARC)", isOn: b.checkEmailDNS)
                        }
                        Toggle("Avisarme con una notificación", isOn: b.notify)
                        Toggle("En pausa", isOn: b.paused)
                        HStack {
                            Button("Guardar y comprobar") { monitor.upsert(binding.wrappedValue) }
                            Spacer()
                            Button("Eliminar esta web", role: .destructive) { monitor.remove(site) }
                        }
                    }
                    .padding(8)
                }
            }
            .padding(20)
        }
    }

    private func stateTitle(_ s: SiteState) -> String {
        switch s {
        case .up: return String(localized: "Funcionando")
        case .down: return String(localized: "Caída")
        case .unknown: return String(localized: "Sin comprobar")
        }
    }

    private func card(_ title: LocalizedStringKey, _ value: String, symbol: String, color: Color, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).foregroundStyle(color).lineLimit(2).minimumScaleFactor(0.8)
            if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }
}

// MARK: - Barra de menús

struct MonitorMenuLabel: View {
    @ObservedObject private var monitor = MonitorManager.shared
    var body: some View {
        let n = monitor.downCount
        if n > 0 { Label("\(n)", systemImage: "exclamationmark.triangle.fill") }
        else if monitor.warningCount > 0 { Image(systemName: "exclamationmark.circle.fill") }
        else { Image(systemName: "waveform.path.ecg") }
    }
}

struct MonitorMenuContent: View {
    @ObservedObject private var monitor = MonitorManager.shared
    @ObservedObject private var backup = BackupManager.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Monitor de webs").font(.headline)
                Spacer()
                Button { monitor.checkAll() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Comprobar todo")
            }
            if monitor.sites.isEmpty {
                Text("No vigilas ninguna web todavía.").foregroundStyle(.secondary).font(.callout)
            }
            ForEach(monitor.sites) { site in
                let st = monitor.state(of: site.id)
                HStack(spacing: 8) {
                    StatusDot(state: site.paused ? .unknown : st.state)
                    Text(site.displayName).lineLimit(1)
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(site.paused ? String(localized: "En pausa") : (st.responseMs.map { "\($0) ms" } ?? "—")).font(.caption)
                        if let d = MonitorManager.daysLeft(st.sslExpiry) {
                            Text("SSL \(daysText(d))").font(.caption2).foregroundStyle(daysColor(d, warn: 14))
                        }
                        if let d = MonitorManager.daysLeft(st.domainExpiry), d <= 60 {
                            Text("Dominio \(daysText(d))").font(.caption2).foregroundStyle(daysColor(d, warn: 30))
                        }
                    }
                }
            }
            if !backup.jobs.isEmpty {
                Divider()
                ForEach(backup.jobs) { job in
                    HStack(spacing: 8) {
                        Image(systemName: backup.progress[job.id] != nil ? "arrow.triangle.2.circlepath" : "externaldrive")
                            .foregroundStyle(job.lastOK == false ? .orange : .secondary)
                        Text(job.displayName).lineLimit(1)
                        Spacer(minLength: 12)
                        Text(backup.progress[job.id]?.phase ?? job.lastRun.map { Format.dateFormatter.string(from: $0) } ?? String(localized: "Nunca"))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            Divider()
            Button("Abrir el monitor…") { openWindow(id: "monitor"); NSApp.activate(ignoringOtherApps: true) }
            Button("Copias de seguridad…") { openWindow(id: "backup"); NSApp.activate(ignoringOtherApps: true) }
            Button("Abrir ZarpaFTP") { NSApp.activate(ignoringOtherApps: true); NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil) }
        }
        .padding(14)
        .frame(width: 330)
        .onAppear { monitor.start(); backup.startScheduler() }
    }
}
