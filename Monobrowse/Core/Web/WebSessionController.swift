import Foundation
import Observation
import UIKit
import WebKit

/// Owns the single ephemeral `WKWebView` session for Monobrowse.
/// Enforces monochrome CSS injection, infinite-scroll domain blocking, media dampening,
/// single-tab navigation, and full teardown/wipe on session end.
@MainActor
@Observable
public final class WebSessionController: NSObject, WKNavigationDelegate, WKUIDelegate {
    private enum StorageKeys {
        static let searchEngine = "monobrowse.settings.searchEngine"
    }

    // MARK: - Observable State

    public private(set) var currentURL: URL?
    public var urlInputText: String = ""
    public private(set) var isLoading: Bool = false
    public private(set) var estimatedProgress: Double = 0
    public private(set) var canGoBack: Bool = false
    public private(set) var blockedDomainHost: String?
    public private(set) var errorMessage: String?

    private var _blocklistEnabled: Bool
    public var isBlocklistEnabled: Bool {
        get { _blocklistEnabled }
        set { setBlocklistEnabled(newValue) }
    }

    public private(set) var isBlocklistLocked: Bool

    private var _searchEngine: SearchEngineOption
    public var searchEngine: SearchEngineOption {
        get { _searchEngine }
        set { setSearchEngine(newValue) }
    }

    public private(set) var webView: WKWebView
    public private(set) var webViewRevision: Int = 0

    // MARK: - Internal Dependencies

    @ObservationIgnored private let blocklist: DomainBlocklist
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private var kvoObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var ruleCompilationTask: Task<Void, Never>?

    // MARK: - Initialization

    public init(
        blocklist: DomainBlocklist = DomainBlocklist(),
        userDefaults: UserDefaults = .standard
    ) {
        self.blocklist = blocklist
        self.userDefaults = userDefaults
        self._blocklistEnabled = blocklist.isBlocklistEnabled
        self.isBlocklistLocked = blocklist.isBlocklistLocked

        if let rawEngine = userDefaults.string(forKey: StorageKeys.searchEngine),
           let storedEngine = SearchEngineOption(rawValue: rawEngine) {
            self._searchEngine = storedEngine
        } else {
            self._searchEngine = .duckDuckGo
        }

        let initialWebView = Self.makeConfiguredWebView(
            compiledRuleList: blocklist.isBlocklistEnabled ? blocklist.compiledRuleList : nil
        )
        self.webView = initialWebView

        super.init()

        attachDelegatesAndObservers(to: initialWebView)

        ruleCompilationTask = Task { @MainActor [weak self] in
            await self?.prepareBlocklistRules()
        }
    }

    // MARK: - Public Actions

    /// Compiles the `WKContentRuleList` asynchronously and attaches it to the active `WKWebView`
    /// when the blocklist is enabled.
    public func prepareBlocklistRules() async {
        let compiled = await blocklist.compileRules()
        guard let compiled else {
            return
        }
        applyRuleListToCurrentWebView(compiled)
    }

    /// Resolves raw user input via `URLResolver` (zero network autocomplete) and loads the result.
    public func load(input: String) {
        urlInputText = input
        switch URLResolver.resolve(input, searchEngine: _searchEngine) {
        case .resolved(let url):
            load(url: url)
        case .failure(let message):
            blockedDomainHost = nil
            errorMessage = message
            isLoading = false
        }
    }

    /// Loads a validated `http`/`https` URL, immediately intercepting blocked infinite-scroll domains.
    public func load(url: URL) {
        errorMessage = nil

        guard MonobrowseDeepLink.isSupportedWebURL(url) else {
            blockedDomainHost = nil
            errorMessage = "Only http and https web addresses are supported."
            isLoading = false
            return
        }

        if _blocklistEnabled, let blockedDomain = DomainBlocklist.isBlockedHost(url) {
            webView.stopLoading()
            blockedDomainHost = blockedDomain
            currentURL = url
            urlInputText = url.absoluteString
            isLoading = false
            estimatedProgress = 0
            return
        }

        blockedDomainHost = nil
        currentURL = url
        urlInputText = url.absoluteString
        webView.load(URLRequest(url: url))
    }

    /// Navigates back within the single ephemeral session.
    public func goBack() {
        errorMessage = nil
        if blockedDomainHost != nil {
            blockedDomainHost = nil
            if webView.canGoBack {
                webView.goBack()
            } else {
                syncFromWebView()
            }
            return
        }
        if webView.canGoBack {
            webView.goBack()
        }
    }

    /// Reloads the current page (re-checking blocklist status).
    public func reload() {
        errorMessage = nil
        if let currentURL {
            if _blocklistEnabled, let blocked = DomainBlocklist.isBlockedHost(currentURL) {
                blockedDomainHost = blocked
                isLoading = false
                return
            }
            if blockedDomainHost != nil {
                load(url: currentURL)
                return
            }
        }

        if let activeURL = webView.url, activeURL.absoluteString != "about:blank" {
            webView.reload()
        } else if let currentURL {
            load(url: currentURL)
        }
    }

    /// Enables or disables the infinite-scroll blocklist unless locked ON.
    public func setBlocklistEnabled(_ enabled: Bool) {
        blocklist.setEnabled(enabled)
        _blocklistEnabled = blocklist.isBlocklistEnabled
        isBlocklistLocked = blocklist.isBlocklistLocked
        applyRuleListToCurrentWebView(blocklist.compiledRuleList)

        if _blocklistEnabled, let currentURL, let blocked = DomainBlocklist.isBlockedHost(currentURL) {
            webView.stopLoading()
            blockedDomainHost = blocked
            isLoading = false
        } else if !_blocklistEnabled {
            blockedDomainHost = nil
        }
    }

    /// Permanently locks the infinite-scroll blocklist ON so it cannot be disabled in-app.
    public func lockBlocklistOn() {
        blocklist.lockBlocklistOn()
        _blocklistEnabled = blocklist.isBlocklistEnabled
        isBlocklistLocked = blocklist.isBlocklistLocked
        applyRuleListToCurrentWebView(blocklist.compiledRuleList)

        if let currentURL, let blocked = DomainBlocklist.isBlockedHost(currentURL) {
            webView.stopLoading()
            blockedDomainHost = blocked
            isLoading = false
        }
    }

    /// Updates and persists the search engine preference.
    public func setSearchEngine(_ option: SearchEngineOption) {
        _searchEngine = option
        userDefaults.set(option.rawValue, forKey: StorageKeys.searchEngine)
    }

    /// Stops all active loading, wipes the ephemeral `WKWebsiteDataStore`, destroys the old
    /// `WKWebView`, creates a fresh `WKWebView` with a brand-new `nonPersistent()` store,
    /// clears session navigation state, and increments `webViewRevision`.
    public func teardownAndWipe() {
        kvoObservations.forEach { $0.invalidate() }
        kvoObservations.removeAll()

        let oldWebView = webView
        let oldDataStore = oldWebView.configuration.websiteDataStore

        oldWebView.stopLoading()
        oldWebView.navigationDelegate = nil
        oldWebView.uiDelegate = nil
        oldWebView.configuration.userContentController.removeAllUserScripts()
        oldWebView.configuration.userContentController.removeAllContentRuleLists()

        if let blankURL = URL(string: "about:blank") {
            oldWebView.load(URLRequest(url: blankURL))
        }

        let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        Task { @MainActor in
            await oldDataStore.removeData(ofTypes: allTypes, modifiedSince: .distantPast)
        }

        let freshWebView = Self.makeConfiguredWebView(
            compiledRuleList: _blocklistEnabled ? blocklist.compiledRuleList : nil
        )
        webView = freshWebView
        attachDelegatesAndObservers(to: freshWebView)

        currentURL = nil
        urlInputText = ""
        isLoading = false
        estimatedProgress = 0
        canGoBack = false
        blockedDomainHost = nil
        errorMessage = nil
        webViewRevision += 1
    }

    // MARK: - WKNavigationDelegate

    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else {
            return .allow
        }

        if url.absoluteString == "about:blank" {
            return .allow
        }

        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true

        if _blocklistEnabled, let blockedDomain = DomainBlocklist.isBlockedHost(url) {
            if isMainFrame {
                blockedDomainHost = blockedDomain
                errorMessage = nil
                currentURL = url
                urlInputText = url.absoluteString
                isLoading = false
                estimatedProgress = 0
            }
            return .cancel
        }

        // Enforce strictly single-tab browsing for target="_blank" links.
        if navigationAction.targetFrame == nil {
            if MonobrowseDeepLink.isSupportedWebURL(url) {
                webView.load(navigationAction.request)
            }
            return .cancel
        }

        if isMainFrame && !MonobrowseDeepLink.isSupportedWebURL(url) {
            return .cancel
        }

        return .allow
    }

    public func webView(
        _ webView: WKWebView,
        didStartProvisionalNavigation navigation: WKNavigation!
    ) {
        if webView.url?.absoluteString == "about:blank" {
            return
        }
        errorMessage = nil
        isLoading = true
    }

    public func webView(
        _ webView: WKWebView,
        didCommit navigation: WKNavigation!
    ) {
        syncFromWebView()
    }

    public func webView(
        _ webView: WKWebView,
        didFinish navigation: WKNavigation!
    ) {
        isLoading = false
        estimatedProgress = 1.0
        syncFromWebView()
    }

    public func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: any Error
    ) {
        handleNavigationError(error)
    }

    public func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: any Error
    ) {
        handleNavigationError(error)
    }

    // MARK: - WKUIDelegate (Strictly Single Tab)

    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else {
            return nil
        }

        if _blocklistEnabled, let blockedDomain = DomainBlocklist.isBlockedHost(url) {
            blockedDomainHost = blockedDomain
            errorMessage = nil
            currentURL = url
            urlInputText = url.absoluteString
            isLoading = false
            return nil
        }

        if MonobrowseDeepLink.isSupportedWebURL(url) {
            webView.load(navigationAction.request)
        }
        return nil
    }

    // MARK: - WebView Factory & Helpers

    private static func makeConfiguredWebView(
        compiledRuleList: WKContentRuleList?
    ) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.nonPersistent()

        let userContentController = WKUserContentController()
        userContentController.addUserScript(GrayscaleInjector.makeUserScript())
        if let compiledRuleList {
            userContentController.add(compiledRuleList)
        }
        configuration.userContentController = userContentController

        // Media & dopamine dampening
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = false
        configuration.preferences.isElementFullscreenEnabled = false

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsLinkPreview = false
        webView.scrollView.refreshControl = nil
        webView.scrollView.bounces = true
        webView.scrollView.bouncesZoom = true
        return webView
    }

    private func attachDelegatesAndObservers(to webView: WKWebView) {
        webView.navigationDelegate = self
        webView.uiDelegate = self

        let loadingObs = webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.syncFromWebView()
            }
        }
        let progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.syncFromWebView()
            }
        }
        let backObs = webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.syncFromWebView()
            }
        }
        let urlObs = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.syncFromWebView()
            }
        }

        kvoObservations = [loadingObs, progressObs, backObs, urlObs]
    }

    private func syncFromWebView() {
        canGoBack = webView.canGoBack
        isLoading = webView.isLoading
        estimatedProgress = webView.estimatedProgress

        if let activeURL = webView.url,
           activeURL.absoluteString != "about:blank",
           blockedDomainHost == nil {
            currentURL = activeURL
            urlInputText = activeURL.absoluteString
        }
    }

    private func applyRuleListToCurrentWebView(_ ruleList: WKContentRuleList?) {
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        if _blocklistEnabled, let ruleList {
            controller.add(ruleList)
        }
    }

    private func handleNavigationError(_ error: any Error) {
        isLoading = false
        let nsError = error as NSError
        // Ignore expected cancellations (user navigation, redirect, or content-rule-list block).
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && (nsError.code == 102 || nsError.code == 104) {
            return
        }
        if blockedDomainHost != nil {
            return
        }
        errorMessage = error.localizedDescription
    }
}
