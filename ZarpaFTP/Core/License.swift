import AppKit
import StoreKit

/// Prueba gratuita de 7 días y compra única (Mac App Store).
/// La prueba es una compra sin consumo a precio 0, como pide Apple para las apps sin suscripción.
@MainActor
final class LicenseStore: ObservableObject {
    static let shared = LicenseStore()

    static let fullID = "es.davidvazguijarro.zarpaftp.completo"
    static let trialID = "es.davidvazguijarro.zarpaftp.prueba7"
    private static let trialLength: TimeInterval = 7 * 86_400

    enum Status: Equatable {
        case checking, full
        case trial(until: Date)
        case locked(trialUsed: Bool)
    }

    /// Las compilaciones propias (distribution/release.sh) no pasan por la tienda y no tienen límite.
    /// En Xcode (Debug) tampoco, salvo que se arranque con el argumento «-probarCobro YES».
    static var isStoreBuild: Bool {
        #if LOCAL_BUILD
        return false
        #elseif DEBUG
        return UserDefaults.standard.bool(forKey: "probarCobro")
        #else
        return true
        #endif
    }

    @Published private(set) var status: Status = .checking
    @Published private(set) var full: Product?
    @Published private(set) var trial: Product?
    @Published private(set) var busy = false
    @Published var message: String?
    @Published var showPurchase = false

    private var updates: Task<Void, Never>?
    private var pendingStarts: [@MainActor () -> Void] = []

    var isAllowed: Bool {
        switch status {
        case .full, .trial: return true
        case .checking, .locked: return false
        }
    }

    var trialDaysLeft: Int? {
        guard case .trial(let end) = status else { return nil }
        return max(1, Int((end.timeIntervalSinceNow / 86_400).rounded(.up)))
    }

    private init() {
        guard Self.isStoreBuild else {
            status = .full
            return
        }
        // Compras hechas fuera de la app (códigos canjeados, otro Mac, reembolsos).
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result { await transaction.finish() }
                await self?.refresh()
            }
        }
        // La prueba puede caducar con la app abierta.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await LicenseStore.shared.refresh() }
        }
        Task {
            await refresh()
            await loadProducts()
        }
    }

    /// Ejecuta `work` en cuanto haya licencia (tareas en segundo plano al arrancar).
    func whenAllowed(_ work: @escaping @MainActor () -> Void) {
        if isAllowed { work() } else { pendingStarts.append(work) }
    }

    func refresh() async {
        guard Self.isStoreBuild else { return }
        var trialStart: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.revocationDate == nil else { continue }
            if transaction.productID == Self.fullID {
                apply(.full)
                return
            }
            if transaction.productID == Self.trialID { trialStart = transaction.originalPurchaseDate }
        }
        if let trialStart {
            let end = trialStart.addingTimeInterval(Self.trialLength)
            apply(Date() < end ? .trial(until: end) : .locked(trialUsed: true))
        } else {
            apply(.locked(trialUsed: false))
        }
    }

    private func apply(_ new: Status) {
        status = new
        if new == .full { showPurchase = false }
        if isAllowed {
            let work = pendingStarts
            pendingStarts = []
            work.forEach { $0() }
        }
    }

    func loadProducts() async {
        message = nil
        let list = (try? await Product.products(for: [Self.fullID, Self.trialID])) ?? []
        full = list.first { $0.id == Self.fullID }
        trial = list.first { $0.id == Self.trialID }
        if full == nil { message = String(localized: "No se pudo conectar con la App Store.") }
    }

    func buy(_ product: Product) async {
        busy = true
        message = nil
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                if case .verified(let transaction) = result { await transaction.finish() }
                await refresh()
            case .pending:
                message = String(localized: "La compra está pendiente de aprobación.")
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            message = error.localizedDescription
        }
    }

    func restore() async {
        busy = true
        message = nil
        defer { busy = false }
        try? await AppStore.sync()
        await refresh()
        if status != .full { message = String(localized: "No se ha encontrado ninguna compra anterior.") }
    }
}
