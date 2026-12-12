import Foundation

/// Global constants shared across the Monobrowse app, Share Extension, and tests.
public enum MonobrowseConstants: Sendable {
    public static let appGroupID = "group.com.airikura.monobrowse.shared"
    public static let urlScheme = "monobrowse"
    public static let overrideProductID = "com.airikura.monobrowse.override.10min"

    /// Fixed 20-minute daily browsing budget (in seconds). Not user-editable.
    public static let dailyBudgetSeconds: Int = 1_200

    /// Fixed 5-minute active session limit (in seconds) before auto-close & wipe.
    public static let sessionLimitSeconds: Int = 300

    /// Bonus time granted by a single consumable override purchase (10 minutes).
    public static let overrideBonusSeconds: Int = 600

    /// Local hour (24-hour clock) at which the daily budget resets (4:00 AM).
    public static let resetHourLocal: Int = 4

    /// Grace period (in seconds) for quick 2FA/authenticator switches.
    public static let backgroundGraceSeconds: TimeInterval = 30

    /// Maximum background duration (in seconds) before tearing down and wiping the session.
    public static let backgroundWipeSeconds: TimeInterval = 60

    /// Required continuous press-and-hold duration on the friction paywall.
    public static let holdToConfirmSeconds: TimeInterval = 5.0

    /// Exact phrase required when using typed friction confirmation.
    public static let typedConfirmationPhrase = "I need this"
}

/// Supported search engine modes (zero autocomplete or live suggestions).
public enum SearchEngineOption: String, CaseIterable, Codable, Identifiable, Sendable {
    case duckDuckGo
    case kagi
    case google
    case urlOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .duckDuckGo:
            return "DuckDuckGo"
        case .kagi:
            return "Kagi"
        case .google:
            return "Google"
        case .urlOnly:
            return "URL Only"
        }
    }
}

/// Subtle monochrome countdown warnings shown near the end of a session or daily budget.
public enum SessionWarningLevel: String, Equatable, Hashable, Sendable {
    case none
    case oneMinuteLeft
    case thirtySecondsLeft
    case tenSecondsLeft

    public var bannerText: String? {
        switch self {
        case .none:
            return nil
        case .oneMinuteLeft:
            return "Closing in 1m"
        case .thirtySecondsLeft:
            return "Closing in 30s"
        case .tenSecondsLeft:
            return "Closing in 10s"
        }
    }
}

/// Top-level navigation state for Monobrowse.
public enum AppRoute: Equatable, Hashable, Sendable {
    case home
    case activeSession(initialURL: URL)
    case lockedOut
}

/// Deep-link builder and parser for `monobrowse://open?url=<encoded>` and direct `http`/`https` handoff.
public enum MonobrowseDeepLink: Sendable {
    private static let openHost = "open"
    private static let urlQueryItemName = "url"

    /// Validates that a URL uses an allowed web scheme (`http` or `https`).
    public static func isSupportedWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return false
        }
        if let host = url.host, !host.isEmpty {
            return true
        }
        return false
    }

    /// Encodes a target `http`/`https` URL into `monobrowse://open?url=<encoded>`.
    public static func makeOpenURL(target: URL) -> URL? {
        guard isSupportedWebURL(target) else {
            return nil
        }
        var components = URLComponents()
        components.scheme = MonobrowseConstants.urlScheme
        components.host = openHost
        components.queryItems = [
            URLQueryItem(name: urlQueryItemName, value: target.absoluteString)
        ]
        return components.url
    }

    /// Extracts a validated `http`/`https` target URL from either:
    /// - a `monobrowse://open?url=...` deep link, or
    /// - a direct `http`/`https` URL (e.g., when invoked as the system Default Browser).
    public static func extractTargetURL(from incoming: URL) -> URL? {
        guard let scheme = incoming.scheme?.lowercased() else {
            return nil
        }

        if scheme == "http" || scheme == "https" {
            return isSupportedWebURL(incoming) ? incoming : nil
        }

        guard scheme == MonobrowseConstants.urlScheme.lowercased() else {
            return nil
        }

        guard let components = URLComponents(url: incoming, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let hostMatches = components.host?.lowercased() == openHost
        let pathMatches = components.path.lowercased() == "/\(openHost)"
        guard hostMatches || pathMatches else {
            return nil
        }

        guard let rawTarget = components.queryItems?
            .first(where: { $0.name == urlQueryItemName })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawTarget.isEmpty,
              let targetURL = URL(string: rawTarget),
              isSupportedWebURL(targetURL) else {
            return nil
        }

        return targetURL
    }
}

/// App Group UserDefaults handoff store used as a reliable fallback when Share Extension
/// cannot directly invoke `openURL` on the host application.
public enum PendingSharedLinkStore: Sendable {
    public static let pendingURLKey = "pendingSharedURL"

    public static func savePendingURL(
        _ url: URL,
        suiteName: String = MonobrowseConstants.appGroupID
    ) {
        guard MonobrowseDeepLink.isSupportedWebURL(url),
              let defaults = UserDefaults(suiteName: suiteName) else {
            return
        }
        defaults.set(url.absoluteString, forKey: pendingURLKey)
    }

    public static func peekPendingURL(
        suiteName: String = MonobrowseConstants.appGroupID
    ) -> URL? {
        guard let defaults = UserDefaults(suiteName: suiteName),
              let rawValue = defaults.string(forKey: pendingURLKey),
              let url = URL(string: rawValue),
              MonobrowseDeepLink.isSupportedWebURL(url) else {
            return nil
        }
        return url
    }

    public static func consumePendingURL(
        suiteName: String = MonobrowseConstants.appGroupID
    ) -> URL? {
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return nil
        }
        defer {
            defaults.removeObject(forKey: pendingURLKey)
        }
        guard let rawValue = defaults.string(forKey: pendingURLKey),
              let url = URL(string: rawValue),
              MonobrowseDeepLink.isSupportedWebURL(url) else {
            return nil
        }
        return url
    }

    public static func clear(
        suiteName: String = MonobrowseConstants.appGroupID
    ) {
        UserDefaults(suiteName: suiteName)?.removeObject(forKey: pendingURLKey)
    }
}

/// Core contract implemented by `BudgetManager` and consumed across UI, Paywall, and tests.
@MainActor
public protocol BudgetControlling: AnyObject {
    var dailyRemainingSeconds: Int { get }
    var sessionRemainingSeconds: Int { get }
    var isLockedOut: Bool { get }
    var isSessionActive: Bool { get }
    var warningLevel: SessionWarningLevel { get }
    var overridesUsedToday: Int { get }
    var secondsUntilDailyReset: TimeInterval { get }

    @discardableResult
    func startSession() -> Bool

    func endSession()

    func handleAppDidEnterBackground()

    /// Returns `true` if the background duration exceeded the wipe threshold (> 60s)
    /// and the caller must tear down and wipe the active web session.
    @discardableResult
    func handleAppWillEnterForeground() -> Bool

    func creditPaidOverride(seconds: Int)

    func refreshDailyResetIfNeeded()
}
