import Foundation

/// PedalBeat Pro (docs/app-store.md): own MIDI songs, setlists, the Kit Editor, export / import and "Remember for this
/// song". Free for everyone: playing the built-in songs (in the app and as a plug-in in any host) and Bass Follow
/// while it is beta. Pro comes with a one-time purchase, and for `trialDays` from the first use.
///
/// Kept in the app group's defaults, so the app and the plug-in in every host agree: when Pro was first offered
/// (the trial's start) and whether it was bought (the app's StoreKit check writes it; the plug-in checks too).
/// The Mac build outside the App Store (Developer ID, GitHub) can't sell anything: Pro is always on there.
public final class ProAccess: @unchecked Sendable {
    public static let appGroup = "group.com.pedalbeat.app"
    public static let productID = "com.pedalbeat.app.pro"
    public static let trialDays = 14

    public static let shared = ProAccess()

    private let defaults: UserDefaults
    private static let firstUseKey = "pro.firstUse"
    private static let purchasedKey = "pro.purchased"

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults ?? UserDefaults(suiteName: ProAccess.appGroup) ?? .standard
    }

    /// The Mac build outside the App Store: everything is on.
    public static var alwaysPro: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// When Pro was first offered: the trial counts from here (set on the first call).
    public var firstUse: Date {
        if let d = defaults.object(forKey: Self.firstUseKey) as? Date { return d }
        let now = Date()
        defaults.set(now, forKey: Self.firstUseKey)
        return now
    }

    /// Bought (as the last StoreKit check found).
    public var purchased: Bool {
        get { defaults.bool(forKey: Self.purchasedKey) }
        set { defaults.set(newValue, forKey: Self.purchasedKey) }
    }

    /// Whole days of the trial left (0 = over).
    public func trialDaysLeft(now: Date = Date()) -> Int {
        let end = firstUse.addingTimeInterval(TimeInterval(Self.trialDays) * 86_400)
        guard now < end else { return 0 }
        return max(1, Int((end.timeIntervalSince(now) / 86_400).rounded(.up)))
    }

    public func inTrial(now: Date = Date()) -> Bool { trialDaysLeft(now: now) > 0 }

    /// For tests: the trial as if it started `daysAgo` days ago, and not bought.
    public func simulate(trialStartedDaysAgo daysAgo: Double) {
        defaults.set(Date().addingTimeInterval(-daysAgo * 86_400), forKey: Self.firstUseKey)
        purchased = false
    }

    /// Pro features are open: bought, in the trial, or the Mac build outside the App Store.
    public func isPro(now: Date = Date()) -> Bool { Self.alwaysPro || purchased || inTrial(now: now) }
}
