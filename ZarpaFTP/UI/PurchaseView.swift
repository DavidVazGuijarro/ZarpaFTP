import StoreKit
import SwiftUI

/// Pantalla de compra: tapa la ventana cuando no hay licencia y se abre como hoja durante la prueba.
struct PurchaseView: View {
    var canClose = false

    @ObservedObject private var license = LicenseStore.shared
    @Environment(\.dismiss) private var dismiss

    private var trialUsed: Bool {
        switch license.status {
        case .locked(let used): return used
        case .trial: return true
        case .checking, .full: return false
        }
    }

    private var explanation: String {
        if license.status == .locked(trialUsed: true) {
            return String(localized: "Tu prueba de 7 días ha terminado. Tus sitios y ajustes siguen guardados.")
        }
        return String(localized: "Prueba todas las funciones 7 días gratis. Después, un único pago para seguir usándola. Sin suscripciones.")
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("ZarpaFTP completo").font(.title.bold())
            Text(explanation)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let full = license.full {
                Text("Un solo pago de \(full.displayPrice). Para siempre.").font(.headline)
                if !trialUsed, let trial = license.trial {
                    Button("Probar 7 días gratis") { Task { await license.buy(trial) } }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    Button("Comprar por \(full.displayPrice)") { Task { await license.buy(full) } }
                } else {
                    Button("Comprar por \(full.displayPrice)") { Task { await license.buy(full) } }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
            } else {
                Button("Reintentar") { Task { await license.loadProducts() } }
            }
            HStack(spacing: 16) {
                Button("Restaurar compra") { Task { await license.restore() } }
                if #available(macOS 15.0, *) { RedeemCodeButton() }
                if canClose { Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction) }
            }
            .buttonStyle(.link)
            if license.busy { ProgressView().controlSize(.small) }
            if let message = license.message {
                Text(message).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
            Link("Política de privacidad", destination: AppInfo.privacyURL).font(.caption)
        }
        .disabled(license.busy)
        .padding(32)
        .frame(minWidth: 500)
    }
}

/// Para canjear los códigos de regalo creados en App Store Connect.
@available(macOS 15.0, *)
private struct RedeemCodeButton: View {
    @State private var shown = false

    var body: some View {
        Button("Canjear un código") { shown = true }
            .offerCodeRedemption(isPresented: $shown) { _ in
                Task { await LicenseStore.shared.refresh() }
            }
    }
}

private struct LicenseGate: ViewModifier {
    @ObservedObject private var license = LicenseStore.shared

    func body(content: Content) -> some View {
        content
            .overlay {
                if !license.isAllowed {
                    ZStack {
                        Rectangle().fill(.background)
                        if license.status == .checking { ProgressView() } else { PurchaseView() }
                    }
                }
            }
    }
}

extension View {
    /// Bloquea la ventana hasta que haya prueba activa o compra.
    func requiresLicense() -> some View { modifier(LicenseGate()) }
}

/// Aviso discreto con los días que quedan de prueba.
struct TrialBanner: View {
    @ObservedObject private var license = LicenseStore.shared

    var body: some View {
        if let days = license.trialDaysLeft {
            HStack(spacing: 10) {
                Image(systemName: "clock")
                Text("Prueba gratuita · Días restantes: \(days)")
                Spacer()
                Button("Comprar…") { license.showPurchase = true }
                    .controlSize(.small)
            }
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
        }
    }
}
