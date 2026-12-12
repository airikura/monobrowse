import Foundation
import WebKit
import XCTest
@testable import Monobrowse

final class WebEngineTests: XCTestCase {
    private var testSuiteName: String!
    private var testDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        testSuiteName = "com.monobrowse.tests.webengine.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: testSuiteName)!
        testDefaults.removePersistentDomain(forName: testSuiteName)
    }

    override func tearDown() {
        if let testSuiteName {
            testDefaults?.removePersistentDomain(forName: testSuiteName)
        }
        testDefaults = nil
        testSuiteName = nil
        super.tearDown()
    }

    // MARK: - URLResolver Tests

    func testURLResolverSearchEngines() {
        let query = "nearest pharmacy open now"

        let ddg = URLResolver.resolve(query, searchEngine: .duckDuckGo)
        XCTAssertEqual(ddg.url?.scheme, "https")
        XCTAssertEqual(ddg.url?.host, "duckduckgo.com")
        XCTAssertEqual(queryItemValue(named: "q", in: ddg.url), query)

        let kagi = URLResolver.resolve(query, searchEngine: .kagi)
        XCTAssertEqual(kagi.url?.scheme, "https")
        XCTAssertEqual(kagi.url?.host, "kagi.com")
        XCTAssertEqual(kagi.url?.path, "/search")
        XCTAssertEqual(queryItemValue(named: "q", in: kagi.url), query)

        let google = URLResolver.resolve(query, searchEngine: .google)
        XCTAssertEqual(google.url?.scheme, "https")
        XCTAssertEqual(google.url?.host, "www.google.com")
        XCTAssertEqual(google.url?.path, "/search")
        XCTAssertEqual(queryItemValue(named: "q", in: google.url), query)
    }

    func testURLResolverURLOnlyRejectsPlainQueries() {
        let result = URLResolver.resolve("how to boil eggs", searchEngine: .urlOnly)
        XCTAssertNil(result.url)
        XCTAssertNotNil(result.errorMessage)
        XCTAssertTrue(result.errorMessage?.contains("URL Only") == true)

        let singleWord = URLResolver.resolve("weather", searchEngine: .urlOnly)
        XCTAssertNil(singleWord.url)
        XCTAssertNotNil(singleWord.errorMessage)

        let decimalNumber = URLResolver.resolve("3.14", searchEngine: .urlOnly)
        XCTAssertNil(decimalNumber.url)
        XCTAssertNotNil(decimalNumber.errorMessage)
    }

    func testURLResolverBareDomainNormalization() {
        let example = URLResolver.resolve("example.com", searchEngine: .urlOnly)
        XCTAssertEqual(example.url?.absoluteString, "https://example.com")

        let withPath = URLResolver.resolve("docs.swift.org/swift-book?v=6", searchEngine: .duckDuckGo)
        XCTAssertEqual(withPath.url?.absoluteString, "https://docs.swift.org/swift-book?v=6")

        let localhost = URLResolver.resolve("localhost:8080", searchEngine: .urlOnly)
        XCTAssertEqual(localhost.url?.absoluteString, "http://localhost:8080")

        let localhostPath = URLResolver.resolve("localhost:3000/menu", searchEngine: .duckDuckGo)
        XCTAssertEqual(localhostPath.url?.absoluteString, "http://localhost:3000/menu")

        let loopbackIP = URLResolver.resolve("127.0.0.1:8000/status", searchEngine: .urlOnly)
        XCTAssertEqual(loopbackIP.url?.absoluteString, "http://127.0.0.1:8000/status")

        let explicitHTTP = URLResolver.resolve("http://example.com/ticket", searchEngine: .urlOnly)
        XCTAssertEqual(explicitHTTP.url?.absoluteString, "http://example.com/ticket")

        let explicitHTTPS = URLResolver.resolve("  https://example.com/menu.pdf  ", searchEngine: .urlOnly)
        XCTAssertEqual(explicitHTTPS.url?.absoluteString, "https://example.com/menu.pdf")
    }

    func testURLResolverSchemeSafety() {
        let unsafeInputs = [
            "javascript:alert(1)",
            "JAVASCRIPT: void(0)",
            "file:///etc/passwd",
            "data:text/html,<h1>hi</h1>",
            "mailto:user@example.com",
            "tel:+15551234567",
            "ftp://files.example.com/a.txt",
            "about:blank",
            "   ",
            "https://",
        ]

        for input in unsafeInputs {
            for engine in SearchEngineOption.allCases {
                let result = URLResolver.resolve(input, searchEngine: engine)
                XCTAssertNil(result.url, "Expected \(input) to be rejected under \(engine)")
                XCTAssertNotNil(result.errorMessage, "Expected error message for \(input)")
            }
        }
    }

    // MARK: - DomainBlocklist Tests

    func testDomainBlocklistMatchesAllEightDomainsAndSubdomains() {
        let expectedBlockedDomains = [
            "instagram.com",
            "tiktok.com",
            "x.com",
            "twitter.com",
            "reddit.com",
            "youtube.com",
            "facebook.com",
            "threads.net",
        ]

        XCTAssertEqual(DomainBlocklist.blockedDomains.count, 8)
        XCTAssertEqual(Set(DomainBlocklist.blockedDomains), Set(expectedBlockedDomains))

        for domain in expectedBlockedDomains {
            let rootURL = URL(string: "https://\(domain)/")!
            XCTAssertEqual(DomainBlocklist.isBlockedHost(rootURL), domain)

            let wwwURL = URL(string: "https://www.\(domain)/feed")!
            XCTAssertEqual(DomainBlocklist.isBlockedHost(wwwURL), domain)

            let mobileURL = URL(string: "https://m.sub.\(domain)/watch?v=1")!
            XCTAssertEqual(DomainBlocklist.isBlockedHost(mobileURL), domain)

            let fqdnURL = URL(string: "https://\(domain.uppercased())./")!
            XCTAssertEqual(DomainBlocklist.isBlockedHost(fqdnURL), domain)
        }
    }

    func testDomainBlocklistAllowsUtilityAndLookalikeDomains() {
        let allowedURLs = [
            "https://example.com",
            "https://en.wikipedia.org/wiki/Swift",
            "https://spacex.com/launches",
            "https://myx.com",
            "https://notreddit.com",
            "https://duckduckgo.com/?q=instagram.com",
            "https://menu.localrestaurant.org/dinner.pdf",
            "http://localhost:8080/ticket",
        ]

        for rawURL in allowedURLs {
            let url = URL(string: rawURL)!
            XCTAssertNil(
                DomainBlocklist.isBlockedHost(url),
                "Expected utility URL \(rawURL) not to be blocked"
            )
        }
    }

    func testDomainBlocklistRuleListJSONIsValid() throws {
        let data = try XCTUnwrap(DomainBlocklist.ruleListJSON.data(using: .utf8))
        let parsed = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        )

        XCTAssertEqual(parsed.count, DomainBlocklist.blockedDomains.count)

        for rule in parsed {
            let trigger = try XCTUnwrap(rule["trigger"] as? [String: Any])
            let action = try XCTUnwrap(rule["action"] as? [String: Any])
            let urlFilter = try XCTUnwrap(trigger["url-filter"] as? String)
            let actionType = try XCTUnwrap(action["type"] as? String)

            XCTAssertFalse(urlFilter.isEmpty)
            XCTAssertEqual(actionType, "block")
        }
    }

    @MainActor
    func testDomainBlocklistCompilesWithWebKit() async {
        let blocklist = DomainBlocklist(userDefaults: testDefaults)
        let compiled = await blocklist.compileRules()
        XCTAssertNotNil(compiled, "Expected WKContentRuleListStore to compile blocklist JSON cleanly")
        XCTAssertNotNil(blocklist.compiledRuleList)
    }

    @MainActor
    func testDomainBlocklistLockStatePersistsAndPreventsDisabling() {
        let blocklist = DomainBlocklist(userDefaults: testDefaults)
        XCTAssertTrue(blocklist.isBlocklistEnabled)
        XCTAssertFalse(blocklist.isBlocklistLocked)

        blocklist.setEnabled(false)
        XCTAssertFalse(blocklist.isBlocklistEnabled)

        blocklist.lockBlocklistOn()
        XCTAssertTrue(blocklist.isBlocklistEnabled)
        XCTAssertTrue(blocklist.isBlocklistLocked)

        // Attempting to disable after locking must be ignored.
        blocklist.setEnabled(false)
        XCTAssertTrue(blocklist.isBlocklistEnabled)

        // Reloading from UserDefaults preserves the locked-on state.
        let reloaded = DomainBlocklist(userDefaults: testDefaults)
        XCTAssertTrue(reloaded.isBlocklistEnabled)
        XCTAssertTrue(reloaded.isBlocklistLocked)
        reloaded.setEnabled(false)
        XCTAssertTrue(reloaded.isBlocklistEnabled)
    }

    // MARK: - GrayscaleInjector Tests

    @MainActor
    func testGrayscaleInjectorScriptContentAndConfiguration() {
        let expectedCSS =
            "html { filter: grayscale(100%) !important; -webkit-filter: grayscale(100%) !important; }"
        XCTAssertEqual(GrayscaleInjector.cssRule, expectedCSS)

        let source = GrayscaleInjector.scriptSource
        XCTAssertTrue(source.contains(expectedCSS))
        XCTAssertTrue(source.contains("monobrowse-grayscale-style"))
        XCTAssertTrue(source.contains("MutationObserver"))
        // Pure grayscale only: no dark-mode inversion or contrast crushing.
        XCTAssertFalse(source.lowercased().contains("invert("))
        XCTAssertFalse(source.lowercased().contains("contrast("))

        let userScript = GrayscaleInjector.makeUserScript()
        XCTAssertEqual(userScript.injectionTime, .atDocumentStart)
        XCTAssertFalse(userScript.isForMainFrameOnly)
        XCTAssertEqual(userScript.source, source)
    }

    // MARK: - WebSessionController Tests

    @MainActor
    func testWebSessionControllerConfigurationAndMediaDampening() {
        let blocklist = DomainBlocklist(userDefaults: testDefaults)
        let controller = WebSessionController(blocklist: blocklist, userDefaults: testDefaults)
        let config = controller.webView.configuration

        // Ephemeral nonPersistent website data store
        XCTAssertFalse(config.websiteDataStore.isPersistent)

        // Grayscale script attached
        XCTAssertTrue(
            config.userContentController.userScripts.contains {
                $0.source.contains(GrayscaleInjector.styleElementID)
                    && $0.injectionTime == .atDocumentStart
                    && !$0.isForMainFrameOnly
            }
        )

        // Media & dopamine dampening flags
        XCTAssertEqual(config.mediaTypesRequiringUserActionForPlayback, .all)
        XCTAssertTrue(config.allowsInlineMediaPlayback)
        XCTAssertFalse(config.allowsPictureInPictureMediaPlayback)
        XCTAssertFalse(config.preferences.isElementFullscreenEnabled)

        // Pull-to-refresh disabled while preserving zoom bounce for PDFs
        XCTAssertNil(controller.webView.scrollView.refreshControl)
        XCTAssertTrue(controller.webView.scrollView.bouncesZoom)
    }

    @MainActor
    func testWebSessionControllerBlockedHostDetection() {
        let blocklist = DomainBlocklist(userDefaults: testDefaults)
        let controller = WebSessionController(blocklist: blocklist, userDefaults: testDefaults)

        controller.load(input: "https://www.instagram.com/explore")
        XCTAssertEqual(controller.blockedDomainHost, "instagram.com")
        XCTAssertNil(controller.errorMessage)
        XCTAssertFalse(controller.isLoading)

        controller.load(url: URL(string: "https://old.reddit.com/r/all")!)
        XCTAssertEqual(controller.blockedDomainHost, "reddit.com")
    }

    @MainActor
    func testWebSessionControllerTeardownAndWipeResetsStateAndIncrementsRevision() {
        let blocklist = DomainBlocklist(userDefaults: testDefaults)
        let controller = WebSessionController(blocklist: blocklist, userDefaults: testDefaults)

        let originalWebView = controller.webView
        let originalRevision = controller.webViewRevision

        controller.load(url: URL(string: "https://www.tiktok.com/@user")!)
        XCTAssertEqual(controller.blockedDomainHost, "tiktok.com")
        XCTAssertNotNil(controller.currentURL)

        controller.teardownAndWipe()

        XCTAssertEqual(controller.webViewRevision, originalRevision + 1)
        XCTAssertFalse(controller.webView === originalWebView)
        XCTAssertFalse(controller.webView.configuration.websiteDataStore.isPersistent)
        XCTAssertNil(controller.currentURL)
        XCTAssertEqual(controller.urlInputText, "")
        XCTAssertFalse(controller.canGoBack)
        XCTAssertNil(controller.blockedDomainHost)
        XCTAssertNil(controller.errorMessage)
    }

    @MainActor
    func testWebSessionControllerSearchEngineAndBlocklistLock() {
        let blocklist = DomainBlocklist(userDefaults: testDefaults)
        let controller = WebSessionController(blocklist: blocklist, userDefaults: testDefaults)

        XCTAssertEqual(controller.searchEngine, .duckDuckGo)
        controller.setSearchEngine(.kagi)
        XCTAssertEqual(controller.searchEngine, .kagi)

        controller.lockBlocklistOn()
        XCTAssertTrue(controller.isBlocklistLocked)
        XCTAssertTrue(controller.isBlocklistEnabled)

        controller.setBlocklistEnabled(false)
        XCTAssertTrue(controller.isBlocklistEnabled)

        controller.isBlocklistEnabled = false
        XCTAssertTrue(controller.isBlocklistEnabled)
    }

    // MARK: - Helpers

    private func queryItemValue(named name: String, in url: URL?) -> String? {
        guard let url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        return components.queryItems?.first(where: { $0.name == name })?.value
    }
}
