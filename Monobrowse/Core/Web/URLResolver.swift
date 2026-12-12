import Foundation

/// Result of resolving raw user URL/search input without making any network requests.
public enum URLResolutionResult: Equatable, Sendable {
    case resolved(URL)
    case failure(String)

    public var url: URL? {
        if case .resolved(let url) = self {
            return url
        }
        return nil
    }

    public var errorMessage: String? {
        if case .failure(let message) = self {
            return message
        }
        return nil
    }
}

/// Pure, offline resolver converting raw address-bar input into a safe `http`/`https` URL
/// according to the user's selected `SearchEngineOption`. Never performs autocomplete or network calls.
public enum URLResolver: Sendable {
    private static let blockedSchemePrefixes: [String] = [
        "javascript:",
        "data:",
        "file:",
        "vbscript:",
        "blob:",
        "about:",
        "mailto:",
        "tel:",
        "sms:",
        "facetime:",
        "ftp:",
    ]

    /// Resolves raw user input into either a valid `http`/`https` `URL` or an explanatory error.
    public static func resolve(
        _ rawInput: String,
        searchEngine: SearchEngineOption
    ) -> URLResolutionResult {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let prompt = searchEngine == .urlOnly
                ? "Enter a web address (for example, example.com)."
                : "Enter a web address or search query."
            return .failure(prompt)
        }

        let lowercased = trimmed.lowercased()

        // 1. Explicitly reject unsafe or non-web schemes even if followed by whitespace.
        for prefix in blockedSchemePrefixes where lowercased.hasPrefix(prefix) {
            return .failure("Only http and https web addresses are supported.")
        }

        let containsWhitespace = trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil

        // 2. Explicit scheme with "://"
        if let schemeSeparatorRange = trimmed.range(of: "://") {
            let scheme = String(trimmed[..<schemeSeparatorRange.lowerBound]).lowercased()
            guard scheme == "http" || scheme == "https" else {
                return .failure("Only http and https web addresses are supported.")
            }
            guard !containsWhitespace,
                  let components = URLComponents(string: trimmed),
                  let host = components.host,
                  !host.isEmpty,
                  let url = components.url else {
                return .failure("That doesn't look like a valid web address.")
            }
            return .resolved(url)
        }

        // 3. Bare hosts, localhost, IPv4, and host:port (must not contain whitespace)
        if !containsWhitespace {
            if let bareURL = resolveBareAddress(trimmed) {
                return .resolved(bareURL)
            }

            // Reject arbitrary unknown URI schemes like "customapp:foo" (not host:port)
            if hasNonWebColonScheme(trimmed) {
                return .failure("Only http and https web addresses are supported.")
            }
        }

        // 4. Plain search query
        return resolveSearchQuery(trimmed, searchEngine: searchEngine)
    }

    /// Convenience wrapper returning only the resolved `URL?`.
    public static func resolveURL(
        _ rawInput: String,
        searchEngine: SearchEngineOption
    ) -> URL? {
        resolve(rawInput, searchEngine: searchEngine).url
    }

    // MARK: - Helpers

    private static func resolveBareAddress(_ input: String) -> URL? {
        let authority = extractAuthority(from: input)
        guard !authority.isEmpty else {
            return nil
        }

        let (host, port) = splitHostAndPort(authority)
        guard !host.isEmpty else {
            return nil
        }

        if let port {
            guard !port.isEmpty,
                  port.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let portNumber = Int(port),
                  (1...65535).contains(portNumber) else {
                return nil
            }
        }

        let lowerHost = host.lowercased()

        // Localhost or IPv4 defaults to http://
        if lowerHost == "localhost" || isValidIPv4(lowerHost) {
            return buildValidatedURL(scheme: "http", bareInput: input)
        }

        // Standard bare domain (e.g. example.com, docs.swift.org/swift-book, example.com:8080)
        if isValidBareDomain(lowerHost) {
            return buildValidatedURL(scheme: "https", bareInput: input)
        }

        return nil
    }

    private static func buildValidatedURL(scheme: String, bareInput: String) -> URL? {
        let candidate = "\(scheme)://\(bareInput)"
        guard let components = URLComponents(string: candidate),
              let host = components.host,
              !host.isEmpty,
              let url = components.url,
              MonobrowseDeepLink.isSupportedWebURL(url) else {
            return nil
        }
        return url
    }

    private static func extractAuthority(from input: String) -> String {
        let delimiters = CharacterSet(charactersIn: "/?#")
        if let range = input.rangeOfCharacter(from: delimiters) {
            return String(input[..<range.lowerBound])
        }
        return input
    }

    private static func splitHostAndPort(_ authority: String) -> (host: String, port: String?) {
        // Disallow credentials or multiple colons in simple bare addresses.
        guard !authority.contains("@") else {
            return ("", nil)
        }
        let parts = authority.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            return (String(parts[0]), nil)
        case 2:
            return (String(parts[0]), String(parts[1]))
        default:
            return ("", nil)
        }
    }

    private static func isValidIPv4(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else {
            return false
        }
        for octet in octets {
            guard !octet.isEmpty,
                  octet.count <= 3,
                  octet.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(octet),
                  (0...255).contains(value) else {
                return false
            }
        }
        return true
    }

    private static func isValidBareDomain(_ host: String) -> Bool {
        guard host.contains("."),
              !host.hasPrefix("."),
              !host.hasSuffix("."),
              !host.contains("..") else {
            return false
        }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else {
            return false
        }

        for label in labels {
            guard !label.isEmpty,
                  label.count <= 63,
                  !label.hasPrefix("-"),
                  !label.hasSuffix("-") else {
                return false
            }
            let validCharacters = label.allSatisfy { char in
                char.isASCII && (char.isLetter || char.isNumber || char == "-")
            }
            guard validCharacters else {
                return false
            }
        }

        guard let tld = labels.last else {
            return false
        }
        let isAlphaTLD = tld.count >= 2 && tld.allSatisfy { $0.isASCII && $0.isLetter }
        let isPunycodeTLD = tld.hasPrefix("xn--") && tld.count >= 6
        return isAlphaTLD || isPunycodeTLD
    }

    private static func hasNonWebColonScheme(_ input: String) -> Bool {
        guard let colonIndex = input.firstIndex(of: ":") else {
            return false
        }
        let prefix = input[..<colonIndex]
        guard let first = prefix.first, first.isASCII, first.isLetter else {
            return false
        }
        return prefix.allSatisfy { char in
            char.isASCII && (char.isLetter || char.isNumber || char == "+" || char == "-" || char == ".")
        }
    }

    private static func resolveSearchQuery(
        _ query: String,
        searchEngine: SearchEngineOption
    ) -> URLResolutionResult {
        switch searchEngine {
        case .duckDuckGo:
            var components = URLComponents()
            components.scheme = "https"
            components.host = "duckduckgo.com"
            components.path = "/"
            components.queryItems = [URLQueryItem(name: "q", value: query)]
            guard let url = components.url else {
                return .failure("Could not construct search URL.")
            }
            return .resolved(url)

        case .kagi:
            var components = URLComponents()
            components.scheme = "https"
            components.host = "kagi.com"
            components.path = "/search"
            components.queryItems = [URLQueryItem(name: "q", value: query)]
            guard let url = components.url else {
                return .failure("Could not construct search URL.")
            }
            return .resolved(url)

        case .google:
            var components = URLComponents()
            components.scheme = "https"
            components.host = "www.google.com"
            components.path = "/search"
            components.queryItems = [URLQueryItem(name: "q", value: query)]
            guard let url = components.url else {
                return .failure("Could not construct search URL.")
            }
            return .resolved(url)

        case .urlOnly:
            return .failure("URL Only mode is enabled. Enter a full web address such as example.com.")
        }
    }
}
