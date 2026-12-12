import SwiftUI

/// Top-level route coordinator wiring `BudgetManager`, `WebSessionController`, `PaywallStore`,
/// and modal presentations (`QRScannerView`, `SettingsView`, `OnboardingChecklistView`).
public struct RootCoordinatorView: View {
    public let budgetManager: BudgetManager
    public let webController: WebSessionController
    public let paywallStore: PaywallStore

    @Binding private var incomingURL: URL?
    private let backgroundWipeToken: Int
    private let foregroundRefreshToken: Int

    @State private var route: AppRoute = .home
    @State private var isShowingQRScanner: Bool = false
    @State private var isShowingSettings: Bool = false
    @State private var isShowingOnboarding: Bool = false
    @State private var homeErrorMessage: String?
    @State private var hasInitializedLaunchState: Bool = false

    public init(
        budgetManager: BudgetManager,
        webController: WebSessionController,
        paywallStore: PaywallStore,
        incomingURL: Binding<URL?>,
        backgroundWipeToken: Int = 0,
        foregroundRefreshToken: Int = 0
    ) {
        self.budgetManager = budgetManager
        self.webController = webController
        self.paywallStore = paywallStore
        self._incomingURL = incomingURL
        self.backgroundWipeToken = backgroundWipeToken
        self.foregroundRefreshToken = foregroundRefreshToken
    }

    public var body: some View {
        ZStack {
            MonoTheme.background
                .ignoresSafeArea()

            switch route {
            case .home:
                HomeView(
                    budgetManager: budgetManager,
                    searchEngine: webController.searchEngine,
                    errorMessage: homeErrorMessage,
                    onSubmitInput: { rawInput in
                        handleHomeInput(rawInput)
                    },
                    onScanQR: {
                        homeErrorMessage = nil
                        isShowingQRScanner = true
                    },
                    onOpenSettings: {
                        isShowingSettings = true
                    },
                    onOpenSetupGuide: {
                        isShowingOnboarding = true
                    }
                )

            case .activeSession:
                BrowserSessionView(
                    budgetManager: budgetManager,
                    webController: webController,
                    onClose: {
                        handleManualSessionClose()
                    }
                )

            case .lockedOut:
                FrictionPaywallView(
                    budgetManager: budgetManager,
                    paywallStore: paywallStore,
                    onOverrideGranted: {
                        handleOverrideGranted()
                    }
                )
            }
        }
        .tint(MonoTheme.primaryText)
        .onAppear {
            wireCallbacks()
            applyInitialLaunchStateIfNeeded()
        }
        .onChange(of: incomingURL) { _, newURL in
            guard let url = newURL else { return }
            incomingURL = nil
            openTargetURL(url)
        }
        .onChange(of: backgroundWipeToken) { _, _ in
            handleBackgroundWipe()
        }
        .onChange(of: foregroundRefreshToken) { _, _ in
            handleForegroundRefresh()
        }
        .fullScreenCover(isPresented: $isShowingQRScanner) {
            QRScannerView(
                onURLScanned: { scannedURL in
                    isShowingQRScanner = false
                    openTargetURL(scannedURL)
                },
                onCancel: {
                    isShowingQRScanner = false
                }
            )
            .tint(MonoTheme.primaryText)
        }
        .sheet(isPresented: $isShowingSettings) {
            SettingsView(
                webController: webController,
                onOpenSetupGuide: {
                    isShowingSettings = false
                    Task { @MainActor in
                        isShowingOnboarding = true
                    }
                },
                onDismiss: {
                    isShowingSettings = false
                }
            )
            .tint(MonoTheme.primaryText)
        }
        .sheet(isPresented: $isShowingOnboarding) {
            OnboardingChecklistView(
                onDismiss: {
                    isShowingOnboarding = false
                }
            )
            .tint(MonoTheme.primaryText)
        }
        .transaction { $0.animation = nil }
    }

    // MARK: - Wiring & Launch State

    private func wireCallbacks() {
        budgetManager.onSessionExpired = {
            handleSessionExpired()
        }
        budgetManager.onDailyBudgetExhausted = {
            handleDailyBudgetExhausted()
        }
        paywallStore.onVerifiedOverride = {
            budgetManager.creditPaidOverride(seconds: MonobrowseConstants.overrideBonusSeconds)
            handleOverrideGranted()
        }
    }

    private func applyInitialLaunchStateIfNeeded() {
        guard !hasInitializedLaunchState else { return }
        hasInitializedLaunchState = true

        let arguments = ProcessInfo.processInfo.arguments

        if arguments.contains(BudgetManager.debugLockedOutArgument) {
            route = .lockedOut
            return
        }

        budgetManager.refreshDailyResetIfNeeded()

        if budgetManager.isLockedOut {
            route = .lockedOut
            return
        }

        if let launchURL = Self.extractLaunchOpenURL(from: arguments) {
            openTargetURL(launchURL)
            return
        }

        if let pending = incomingURL {
            incomingURL = nil
            openTargetURL(pending)
            return
        }

        if let sharedURL = PendingSharedLinkStore.consumePendingURL() {
            openTargetURL(sharedURL)
            return
        }

        route = .home
    }

    // MARK: - Navigation & Session Transitions

    private func handleHomeInput(_ rawInput: String) {
        budgetManager.refreshDailyResetIfNeeded()
        if budgetManager.isLockedOut {
            route = .lockedOut
            return
        }

        switch URLResolver.resolve(rawInput, searchEngine: webController.searchEngine) {
        case .resolved(let url):
            homeErrorMessage = nil
            openTargetURL(url)
        case .failure(let message):
            homeErrorMessage = message
        }
    }

    private func openTargetURL(_ url: URL) {
        isShowingQRScanner = false
        isShowingSettings = false
        isShowingOnboarding = false
        homeErrorMessage = nil

        budgetManager.refreshDailyResetIfNeeded()
        guard !budgetManager.isLockedOut else {
            webController.teardownAndWipe()
            route = .lockedOut
            return
        }

        if !budgetManager.isSessionActive {
            guard budgetManager.startSession() else {
                route = .lockedOut
                return
            }
        }

        webController.load(url: url)
        route = .activeSession(initialURL: url)
    }

    private func handleSessionExpired() {
        webController.teardownAndWipe()
        if budgetManager.isLockedOut || budgetManager.dailyRemainingSeconds <= 0 {
            route = .lockedOut
        } else {
            route = .home
        }
    }

    private func handleDailyBudgetExhausted() {
        webController.teardownAndWipe()
        route = .lockedOut
    }

    private func handleManualSessionClose() {
        if budgetManager.isLockedOut || budgetManager.dailyRemainingSeconds <= 0 {
            route = .lockedOut
        } else {
            route = .home
        }
    }

    private func handleBackgroundWipe() {
        if webController.currentURL != nil || webController.blockedDomainHost != nil {
            webController.teardownAndWipe()
        }
        budgetManager.refreshDailyResetIfNeeded()
        if budgetManager.isLockedOut || budgetManager.dailyRemainingSeconds <= 0 {
            route = .lockedOut
        } else {
            route = .home
        }
    }

    private func handleForegroundRefresh() {
        if ProcessInfo.processInfo.arguments.contains(BudgetManager.debugLockedOutArgument),
           budgetManager.isLockedOut {
            route = .lockedOut
            return
        }

        if budgetManager.isLockedOut {
            if case .activeSession = route {
                webController.teardownAndWipe()
                budgetManager.endSession()
            }
            route = .lockedOut
        } else if route == .lockedOut {
            route = .home
        }
    }

    private func handleOverrideGranted() {
        budgetManager.refreshDailyResetIfNeeded()
        if !budgetManager.isLockedOut {
            route = .home
        }
    }

    // MARK: - Automated Verification Launch Arguments

    private static func extractLaunchOpenURL(from arguments: [String]) -> URL? {
        guard let flagIndex = arguments.firstIndex(of: "-monobrowse-open-url"),
              arguments.indices.contains(flagIndex + 1) else {
            return nil
        }
        let raw = arguments[flagIndex + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        if let direct = URL(string: raw),
           let extracted = MonobrowseDeepLink.extractTargetURL(from: direct) {
            return extracted
        }

        return URLResolver.resolveURL(raw, searchEngine: .urlOnly)
    }
}
