import SwiftUI
import StoreKit

/// PedalBeat Pro through the App Store (StoreKit 2): the product, whether it is owned, purchases from other devices
/// and refunds as they come in. What it finds goes to `ProAccess` (the app group), so the plug-in in every host sees
/// it too. The purchase itself is made with SwiftUI's `purchase` action (`ProView`).
@MainActor
final class ProStore: ObservableObject {
    let access = ProAccess.shared
    @Published private(set) var product: Product?
    @Published private(set) var purchased: Bool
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
        default: break
        }
        purchased = ProAccess.alwaysPro || access.purchased
        _ = access.firstUse   // the trial starts with the first launch
        guard !ProAccess.alwaysPro else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh(); await loadProduct() }
    }

    deinit { updates?.cancel() }

    /// Pro features open now (bought, in the trial, or the Mac build).
    var isPro: Bool { purchased || access.isPro() }
    var trialDaysLeft: Int { access.trialDaysLeft() }

    func loadProduct() async {
        guard product == nil, !ProAccess.alwaysPro else { return }
        product = try? await Product.products(for: [ProAccess.productID]).first
    }

    /// Whether Pro is owned, from the App Store's entitlements (a refund takes it away).
    func refresh() async {
        guard !ProAccess.alwaysPro else { return }
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, t.productID == ProAccess.productID, t.revocationDate == nil { owned = true }
        }
        set(owned)
    }

    /// After SwiftUI's `purchase` action.
    func handle(_ result: Product.PurchaseResult) async {
        switch result {
        case .success(.verified(let t)):
            await t.finish()
            set(true)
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
            message = purchased ? nil : "No PedalBeat Pro purchase was found for this Apple Account."
            if purchased { prompt = nil }
        } catch {
            message = "Restore failed: \(error.localizedDescription)"
        }
    }

    private func set(_ owned: Bool) {
        access.purchased = owned
        if purchased != owned { purchased = owned }
    }
}

/// What PedalBeat Pro adds (the reason a sheet names).
enum ProFeature: String, Identifiable {
    case importMIDI = "Your own MIDI songs"
    case setlists = "Setlists"
    case kitEditor = "The Kit Editor"
    case export = "Export and import"
    case pin = "Remember for this song"
    case general = "PedalBeat Pro"
    var id: String { rawValue }
}
