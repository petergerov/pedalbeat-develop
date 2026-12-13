import Foundation

/// PedalBeat Pro (docs/app-store.md): own MIDI songs, setlists, the Kit Editor, export / import and "Remember for this
/// song". Free for everyone: playing the built-in songs (in the app and as a plug-in in any host) and Bass Follow
/// while it is beta. Pro comes with a one-time purchase (`productID`), or for `trialDays` with the free trial.
///
/// The trial is a free in-app purchase (`trialProductID`, 0 €, non-consumable), as App Review Guideline 3.1.1 asks for
/// time-based trials of non-subscription apps. It belongs to the Apple Account, not the device: deleting and
/// reinstalling the app, or another device, finds it again with its date, so the trial can't start over.
///
/// What StoreKit found is kept in the app group's defaults, so the app and the plug-in in every host agree (the
/// plug-in checks StoreKit too). The Mac build outside the App Store (Developer ID, GitHub) can't sell anything: Pro
/// is always on there.
public final class ProAccess: @unchecked Sendable {
    public static let appGroup = "group.com.pedalbeat.app"
    public static let productID = "com.pedalbeat.app.pro"
    public static let trialProductID = "com.pedalbeat.app.trial7"
    public static let trialDays = 7

    public static let shared = ProAccess()

    private let defaults: UserDefaults
    private static let trialStartKey = "pro.trialStart"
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

    /// When the free trial was started (the trial purchase's date), nil = not yet.
    public var trialStart: Date? {
        get { defaults.object(forKey: Self.trialStartKey) as? Date }
        set { defaults.set(newValue, forKey: Self.trialStartKey) }
    }

    /// Bought (as the last StoreKit check found).
    public var purchased: Bool {
        get { defaults.bool(forKey: Self.purchasedKey) }
        set { defaults.set(newValue, forKey: Self.purchasedKey) }
    }

    /// Whole days of the trial left (0 = over, or not started).
    public func trialDaysLeft(now: Date = Date()) -> Int {
        guard let start = trialStart else { return 0 }
        let end = start.addingTimeInterval(TimeInterval(Self.trialDays) * 86_400)
        guard now < end else { return 0 }
        return max(1, Int((end.timeIntervalSince(now) / 86_400).rounded(.up)))
    }

    public func inTrial(now: Date = Date()) -> Bool { trialDaysLeft(now: now) > 0 }
    /// The trial was started once (running or over): it can't be started again.
    public var trialUsed: Bool { trialStart != nil }

    /// For tests: the trial as if it started `daysAgo` days ago (nil: never), and not bought.
    public func simulate(trialStartedDaysAgo daysAgo: Double?) {
        trialStart = daysAgo.map { Date().addingTimeInterval(-$0 * 86_400) }
        purchased = false
    }

    /// Pro features are open: bought, in the trial, or the Mac build outside the App Store.
    public func isPro(now: Date = Date()) -> Bool { Self.alwaysPro || purchased || inTrial(now: now) }
}
