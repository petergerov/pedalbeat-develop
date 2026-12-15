import SwiftUI
import StoreKit

/// PedalBeat Pro through the App Store (StoreKit 2): the Pro product and the free 7-day trial (a 0 € purchase, so it
/// belongs to the Apple Account and survives reinstalling), whether they are owned, purchases from other devices and
/// refunds as they come in. What it finds goes to `ProAccess` (the app group), so the plug-in in every host sees it
/// too. Purchases are made with SwiftUI's `purchase` action (`ProView`).
@MainActor
final class ProStore: ObservableObject {
    let access = ProAccess.shared
    @Published private(set) var product: Product?
    @Published private(set) var trialProduct: Product?
    @Published private(set) var purchased: Bool
    /// When the trial was started (nil = not yet), as StoreKit found it.
    @Published private(set) var trialStart: Date?
    /// A Pro feature the user tried (shown as the sheet's reason), or nil.
    @Published var prompt: ProFeature?
    /// Shown in the sheet after a failed purchase or restore.
    @Published var message: String?
    private var updates: Task<Void, Never>?

    init() {
        // PEDALBEAT_TEST_PRO=expired / trial (environment): the trial over, or just begun, for tests and screenshots.
        switch ProcessInfo.processInfo.environment["PEDALBEAT_TEST_PRO"] {
        case "expired": access.simulate(trialStartedDaysAgo: 30)
        case "trial": access.simulate(trialStartedDaysAgo: 2)
        case "new": access.simulate(trialStartedDaysAgo: nil)
        default: break
        }
        purchased = ProAccess.alwaysPro || access.purchased
        trialStart = access.trialStart
        guard !ProAccess.alwaysPro else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        // A test state stays as set (the StoreKit check would overwrite it).
        guard ProcessInfo.processInfo.environment["PEDALBEAT_TEST_PRO"] == nil else { return }
        Task { await refresh(); await loadProduct() }
    }

    deinit { updates?.cancel() }

    /// Pro features open now (bought, in the trial, or the Mac build).
    var isPro: Bool { purchased || access.isPro() }
    var trialDaysLeft: Int { access.trialDaysLeft() }
    /// PEDALBEAT_TEST_PRICE=9,99 € (environment): a price shown before the products load, for the screenshots App
    /// Review asks for with each in-app purchase.
    let testPrice = ProcessInfo.processInfo.environment["PEDALBEAT_TEST_PRICE"]
    /// The Pro price as the App Store shows it (nil while loading).
    var priceText: String? { product?.displayPrice ?? testPrice }
    var trialReady: Bool { trialProduct != nil || testPrice != nil }
    /// The trial can still be started (never started on this Apple Account).
    var canStartTrial: Bool { !purchased && trialStart == nil }

    func loadProduct() async {
        guard product == nil || trialProduct == nil, !ProAccess.alwaysPro else { return }
        let products = (try? await Product.products(for: [ProAccess.productID, ProAccess.trialProductID])) ?? []
        product = products.first { $0.id == ProAccess.productID }
        trialProduct = products.first { $0.id == ProAccess.trialProductID }
    }

    /// Whether Pro is owned and when the trial started, from the App Store's entitlements (a refund takes Pro away).
    func refresh() async {
        guard !ProAccess.alwaysPro else { return }
        var owned = false
        var started: Date?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil else { continue }
            if t.productID == ProAccess.productID { owned = true }
            if t.productID == ProAccess.trialProductID { started = min(started ?? t.purchaseDate, t.purchaseDate) }
        }
        set(owned)
        setTrial(started)
    }

    /// After SwiftUI's `purchase` action.
    func handle(_ result: Product.PurchaseResult) async {
        switch result {
        case .success(.verified(let t)):
            await t.finish()
            if t.productID == ProAccess.trialProductID {
                setTrial(t.originalPurchaseDate)
            } else {
                set(true)
            }
            prompt = nil
        case .success(.unverified):
            message = "The App Store couldn't confirm the purchase. Please try Restore Purchases."
        case .pending:
            message = "The purchase is waiting for approval (for example Ask to Buy)."
        case .userCancelled:
            break
        @unknown default:
            break
        }
    }

    func restore() async {
        do {
            try await AppStore.sync()
            await refresh()
            message = purchased || trialStart != nil ? nil : "No PedalBeat Pro purchase was found for this Apple Account."
            if purchased { prompt = nil }
        } catch {
            message = "Restore failed: \(error.localizedDescription)"
        }
    }

    private func set(_ owned: Bool) {
        access.purchased = owned
        if purchased != owned { purchased = owned }
    }

    /// The trial's start as StoreKit has it; a start known here (an earlier check) is kept if StoreKit has none now.
    private func setTrial(_ start: Date?) {
        guard let start else { return }
        access.trialStart = start
        if trialStart != start { trialStart = start }
    }
}

/// What PedalBeat Pro adds (the reason a sheet names).
enum ProFeature: String, Identifiable {
    case importMIDI = "Your own MIDI songs"
    case setlists = "Setlists"
    case kitEditor = "The Kit Editor"
    case export = "Export and import"
    case pin = "Remember for this song"
    case songCharts = "The song map"
    case general = "PedalBeat Pro"
    var id: String { rawValue }
}
