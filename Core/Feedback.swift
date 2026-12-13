import Foundation

/// Feedback by e-mail to pedalbeat@gerov.com: the address, the subject and a body that ends with what helps to answer
/// (version, device, system, where PedalBeat runs, Pro). The user sees all of it in the mail before sending; nothing
/// is sent without them.
public enum Feedback {
    public static let address = "pedalbeat@gerov.com"
    public static let subject = "PedalBeat Feedback"

    /// The mail's text: room to write, then the details.
    public static func body(host: String) -> String {
        "\n\n\n---\n" + details(host: host).map { "\($0.0): \($0.1)" }.joined(separator: "\n")
    }

    /// Version, device, system, where PedalBeat runs (`host`: "PedalBeat app", "Audio Unit"), Pro.
    public static func details(host: String) -> [(String, String)] {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        var system = ProcessInfo.processInfo.operatingSystemVersionString
        if ProcessInfo.processInfo.isiOSAppOnMac { system += ", iPad app on a Mac" }
        let pro = ProAccess.shared
        let proState = ProAccess.alwaysPro ? "Mac (all included)"
            : pro.purchased ? "Pro" : pro.inTrial() ? "Pro trial, \(pro.trialDaysLeft()) days left"
            : pro.trialUsed ? "Free (trial over)" : "Free"
        return [("PedalBeat", version), ("Device", model), ("System", system), ("Running as", host), ("Edition", proState)]
    }

    /// A `mailto:` link with the subject and the body.
    public static func mailURL(host: String) -> URL? {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = address
        c.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body(host: host))]
        return c.url
    }

    /// The hardware model, e.g. "iPad16,3" or "Mac15,8".
    static var model: String {
        #if os(macOS)
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &bytes, &size, nil, 0)
        return String(cString: bytes)
        #else
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim + " (Simulator)" }
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        #endif
    }
}
