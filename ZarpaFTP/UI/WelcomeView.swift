import SwiftUI

/// Guía de bienvenida: se muestra la primera vez y se puede reabrir desde Ayuda > Bienvenida.
struct WelcomeView: View {
    var onFinish: () -> Void

    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var access = AccessManager.shared
    @State private var page = 0
    private let lastPage = 3

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch page {
                case 0: intro
                case 1: connect
                case 2: permissions
                default: personalize
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 36)
            .padding(.top, 28)
            .id(page)
            .transition(.opacity)

            Divider()
            HStack {
                Button("Omitir") { onFinish() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .opacity(page == lastPage ? 0 : 1)
                Spacer()
                HStack(spacing: 7) {
                    ForEach(0...lastPage, id: \.self) { i in
                        Circle()
                            .fill(i == page ? settings.theme.color : Color.secondary.opacity(0.3))
                            .frame(width: 7, height: 7)
                    }
                }
                Spacer()
                if page > 0 {
                    Button("Atrás") { withAnimation(.easeInOut(duration: 0.2)) { page -= 1 } }
                }
                if page < lastPage {
                    Button("Siguiente") { withAnimation(.easeInOut(duration: 0.2)) { page += 1 } }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Empezar") { onFinish() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(16)
        }
        .frame(width: 560, height: 460)
        .interactiveDismissDisabled()
    }

    // MARK: Páginas

    private var intro: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            Text("Te damos la bienvenida a ZarpaFTP")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            Text("Transfiere archivos entre tu Mac y cualquier servidor de forma rápida y segura, con SFTP, FTPS o FTP.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
        }
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Conecta sin pensar en protocolos").font(.title.bold())
            Text("Escribe el servidor, tu usuario y tu contraseña. En modo Automático, ZarpaFTP prueba por ti las conexiones de la más segura a la menos segura:")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                row("lock.shield", "SFTP", "Cifrado SSH. La mejor opción si el servidor la ofrece.")
                row("lock", "FTPS", "FTP cifrado con TLS, explícito o implícito.")
                row("lock.open", "FTP", "Sin cifrar. Solo se usa si no queda otra, y te avisa.")
            }
            Text("Guarda tus servidores en el gestor de sitios para conectarte con un solo clic.")
                .foregroundStyle(.secondary)
            Button("Importar sitios…") { SiteImport.run() }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Tus archivos, con tu permiso").font(.title.bold())
            Text("macOS protege tus carpetas: una app solo puede ver las que tú le concedes. Dale acceso a tu carpeta personal una vez y ZarpaFTP lo recordará.")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Image(systemName: access.grantedFolders.isEmpty ? "folder.badge.questionmark" : "checkmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(access.grantedFolders.isEmpty ? Color.secondary : Color.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(access.grantedFolders.isEmpty ? String(localized: "Aún no has concedido acceso") : String(localized: "Acceso concedido"))
                        .font(.headline)
                    if let first = access.grantedFolders.first {
                        Text(first.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer()
                Button(access.grantedFolders.isEmpty ? String(localized: "Dar acceso a mi carpeta personal…") : String(localized: "Añadir otra carpeta…")) {
                    access.requestAccess()
                }
            }
            .padding(14)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            Text("Puedes cambiarlo cuando quieras en Ajustes. ZarpaFTP no envía tus archivos ni tus datos a ningún sitio salvo al servidor que elijas.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var personalize: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Hazlo tuyo").font(.title.bold())
            Text("Elige cómo quieres ver ZarpaFTP. Puedes cambiarlo después en Ajustes.")
                .foregroundStyle(.secondary)
            AppearanceControls()
            Spacer(minLength: 0)
            Label("Pulsa ⌘? en cualquier momento para abrir la ayuda.", systemImage: "questionmark.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(settings.theme.color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary)
            }
        }
    }
}
