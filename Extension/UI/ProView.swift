import SwiftUI
import StoreKit

/// PedalBeat Pro: what it adds, the free 7-day trial (started here, a 0 € purchase), the purchase (one time) and
/// Restore Purchases. Shown when a Pro feature is tried without Pro, and from Settings. Before the trial starts it says
/// how long it lasts, what locks after it and what Pro costs (App Review Guideline 3.1.1).
struct ProView: View {
    @ObservedObject var pro: ProStore
    let reason: ProFeature
    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchase) private var purchase
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            // The text scrolls; the buttons stay at the bottom, always in reach.
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ProHeader(reason: reason, pro: pro)
                    ProFeatureList()
                    Text("Playing stays free: the built-in songs, the pedal, fills and parts, the kits, the plug-in in other apps, and Follow my guitar while it is beta.")
                        .font(.callout).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    if let m = pro.message {
                        Text(m).font(.callout).foregroundStyle(Theme.accent).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(24)
            }
            ProActions(pro: pro, busy: $busy, buy: { buy(pro.product) }, startTrial: { buy(pro.trialProduct) },
                       dismiss: { dismiss() })
                .padding(.horizontal, 24).padding(.vertical, 16)
                .background(Theme.panel)
        }
        .frame(minWidth: 360, idealWidth: 440, minHeight: 420)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .task { await pro.loadProduct() }
    }

    /// Buys Pro, or starts the trial (its 0 € product).
    private func buy(_ product: Product?) {
        guard let product else { return }
        busy = true
        pro.message = nil
        Task {
            defer { busy = false }
            do {
                await pro.handle(try await purchase(product))
                if pro.isPro { dismiss() }
            } catch {
                pro.message = "The purchase didn't go through: \(error.localizedDescription)"
            }
        }
    }
}

private struct ProHeader: View {
    let reason: ProFeature
    @ObservedObject var pro: ProStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("PedalBeat Pro", systemImage: "star.circle.fill")
                .font(.title2.bold()).foregroundStyle(Theme.accent)
            if pro.purchased {
                Text("Thank you! Pro is yours on every device with your Apple Account.").font(.headline)
            } else if pro.trialDaysLeft > 0 {
                Text(pro.trialDaysLeft == 1 ? "Your Pro trial: 1 day left." : "Your Pro trial: \(pro.trialDaysLeft) days left.")
                    .font(.headline)
            } else if pro.canStartTrial {
                Text(reason == .general ? "Try every Pro feature free for 7 days." : "\(reason.rawValue) is part of PedalBeat Pro. Try it free for 7 days.")
                    .font(.headline)
            } else {
                Text(reason == .general ? "Your Pro trial has ended." : "\(reason.rawValue) is part of PedalBeat Pro.")
                    .font(.headline)
            }
            Text("One purchase, no subscription.").font(.callout).foregroundStyle(Theme.dim)
        }
    }
}

private struct ProFeatureList: View {
    private let items: [(String, String, String)] = [
        ("music.note.list", "The song map", "For a thousand well-known songs: where you are in the song, its sections and chords, and what comes next."),
        ("square.and.arrow.down", "Your own MIDI songs", "Import a whole song from one MIDI file: intro, grooves, fills, ending, bass and percussion."),
        ("list.number", "Setlists", "Your songs for a gig in order, each at its tempo, stepped with the pedal."),
        ("slider.horizontal.3", "Kit Editor", "Build your own kit from the sounds you like."),
        ("square.and.arrow.up", "Export and import", "A setlist, a song or a kit as one file, for a bandmate or another device."),
        ("pin.fill", "Remember for this song", "Each song keeps its own kit, bass, levels and feel."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(items, id: \.1) { icon, title, text in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(text).font(.callout).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

private struct ProActions: View {
    @ObservedObject var pro: ProStore
    @Binding var busy: Bool
    let buy: () -> Void
    let startTrial: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if pro.purchased {
                Button(action: dismiss) { Text("Done").frame(maxWidth: .infinity) }
                    .buttonStyle(PanelButtonStyle())
                    .keyboardShortcut(.cancelAction)
            } else {
                if pro.canStartTrial {
                    // The trial first: what it is, how long, what locks after, what Pro costs; nothing is charged.
                    Button(action: startTrial) {
                        HStack {
                            if busy { ProgressView().controlSize(.small) }
                            Text(pro.trialReady ? "Try Pro Free for 7 Days" : "Loading…")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PanelButtonStyle(highlight: true))
                    .disabled(busy || !pro.trialReady)
                    Text(trialTerms)
                        .font(.caption).foregroundStyle(Theme.dim)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: buy) {
                    HStack {
                        if busy && !pro.canStartTrial { ProgressView().controlSize(.small) }
                        Text(pro.priceText.map { "Get Pro for \($0)" } ?? "Loading the price…")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PanelButtonStyle(highlight: !pro.canStartTrial))
                .disabled(busy || pro.priceText == nil)
                HStack(spacing: 10) {
                    Button { Task { busy = true; await pro.restore(); busy = false } } label: {
                        Text("Restore Purchases").frame(maxWidth: .infinity)
                    }
                    .disabled(busy)
                    Button(action: dismiss) { Text("Not Now").frame(maxWidth: .infinity) }
                        .keyboardShortcut(.cancelAction)
                }
                .buttonStyle(PanelButtonStyle())
            }
        }
    }

    private var trialTerms: String {
        let price = pro.priceText.map { " for \($0)" } ?? ""
        return "Free for 7 days, once per Apple Account. Then your own MIDI songs, setlists, the Kit Editor, export and per-song settings lock until you get Pro\(price), one purchase. Nothing is charged automatically; what you made keeps working."
    }
}
