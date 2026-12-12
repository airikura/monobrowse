import Foundation
import WebKit

/// Pre-packaged infinite-scroll domain blocklist enforced both via immediate navigation
/// interception (for instant "Blocked for focus" UI) and WebKit `WKContentRuleList`
/// network-level blocking.
@MainActor
public final class DomainBlocklist {
    public nonisolated static let ruleListIdentifier = "com.monobrowse.infinite-scroll-blocklist.v1"

    /// Canonical infinite-scroll domains blocked by default (including all subdomains).
    public nonisolated static let blockedDomains: [String] = [
        "instagram.com",
        "tiktok.com",
        "x.com",
        "twitter.com",
        "reddit.com",
        "youtube.com",
        "facebook.com",
        "threads.net",
    ]

    private enum StorageKeys {
        static let enabled = "monobrowse.blocklist.enabled"
        static let locked = "monobrowse.blocklist.locked"
    }

    private let userDefaults: UserDefaults

    /// Whether the infinite-scroll blocklist is active. Defaults to `true`.
    /// Cannot be disabled once `isBlocklistLocked` is `true`.
    public private(set) var isBlocklistEnabled: Bool

    /// Whether the user has permanently locked the blocklist ON in-app.
    public private(set) var isBlocklistLocked: Bool

    /// Most recently compiled `WKContentRuleList`, if compilation succeeded.
    public private(set) var compiledRuleList: WKContentRuleList?

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        let storedLocked = userDefaults.bool(forKey: StorageKeys.locked)
        self.isBlocklistLocked = storedLocked

        if storedLocked {
            self.isBlocklistEnabled = true
            userDefaults.set(true, forKey: StorageKeys.enabled)
        } else if userDefaults.object(forKey: StorageKeys.enabled) == nil {
            self.isBlocklistEnabled = true
        } else {
            self.isBlocklistEnabled = userDefaults.bool(forKey: StorageKeys.enabled)
        }
    }

    /// Toggles blocklist state unless it has been locked ON.
    public func setEnabled(_ enabled: Bool) {
        if isBlocklistLocked {
            isBlocklistEnabled = true
            userDefaults.set(true, forKey: StorageKeys.enabled)
            return
        }
        isBlocklistEnabled = enabled
        userDefaults.set(enabled, forKey: StorageKeys.enabled)
    }

    /// Permanently locks the blocklist ON so it cannot be turned off in-app.
    public func lockBlocklistOn() {
        isBlocklistLocked = true
        isBlocklistEnabled = true
        userDefaults.set(true, forKey: StorageKeys.locked)
        userDefaults.set(true, forKey: StorageKeys.enabled)
    }

    /// Checks whether `url` matches a blocked infinite-scroll domain (including subdomains)
    /// when this blocklist instance is enabled.
    public func matchedBlockedDomain(for url: URL) -> String? {
        guard isBlocklistEnabled else {
            return nil
        }
        return Self.isBlockedHost(url)
    }

    /// Pure domain-matching check returning the canonical blocked domain (e.g. `"reddit.com"`)
    /// if `url`'s host equals or is a subdomain of any blocked domain, or `nil` otherwise.
    public nonisolated static func isBlockedHost(_ url: URL) -> String? {
        guard var host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        // Strip trailing root dot (FQDN form like "reddit.com.").
        while host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty else {
            return nil
        }

        for domain in blockedDomains {
            if host == domain || host.hasSuffix(".\(domain)") {
                return domain
            }
        }
        return nil
    }

    /// Pre-packaged WebKit Content Blocking JSON string blocking all 8 domains and subdomains.
    /// Uses WebKit's supported DFA regex subset (no alternation or unsupported anchors).
    public nonisolated static let ruleListJSON: String = makeRuleListJSON()

    private nonisolated static func makeRuleListJSON() -> String {
        let rules: [[String: Any]] = blockedDomains.map { domain in
            let escapedDomain = domain.replacingOccurrences(of: ".", with: "\\.")
            let urlFilter = "^https?://([^/:]+\\.)?\(escapedDomain)[:/]"
            return [
                "trigger": [
                    "url-filter": urlFilter,
                    "url-filter-is-case-sensitive": false,
                ],
                "action": [
                    "type": "block",
                ],
            ]
        }

        guard let data = try? JSONSerialization.data(
            withJSONObject: rules,
            options: [.sortedKeys]
        ), let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    /// Asynchronously compiles the content rule list using `WKContentRuleListStore.default()`
    /// and caches the result in `compiledRuleList`.
    @discardableResult
    public func compileRules() async -> WKContentRuleList? {
        guard let store = WKContentRuleListStore.default() else {
            return nil
        }

        let list = try? await store.compileContentRuleList(
            forIdentifier: Self.ruleListIdentifier,
            encodedContentRuleList: Self.ruleListJSON
        )

        self.compiledRuleList = list
        return list
    }
}
