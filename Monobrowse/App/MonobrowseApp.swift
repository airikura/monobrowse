import SwiftUI

/// Monobrowse iOS entry point.
/// Enforces global monochrome tint, scene lifecycle 2FA grace/wipe rules,
/// Share Extension App Group handoff, Default Browser / custom scheme URL opening,
/// and launch arguments for automated Simulator visual verification.
@main
public struct MonobrowseApp: App {
    @Environment(\.scenePhase) private var scenePhase

    @State private var budgetManager = BudgetManager.shared
    @State private var webController = WebSessionController()
    @State private var paywallStore = PaywallStore()

    @State private var incomingURL: URL?
    @State private var backgroundWipeToken: Int = 0
    @State private var foregroundRefreshToken: Int = 0

    public init() {}

    public var body: some Scene {
        WindowGroup {
            RootCoordinatorView(
                budgetManager: budgetManager,
                webController: webController,
                paywallStore: paywallStore,
                incomingURL: $incomingURL,
                backgroundWipeToken: backgroundWipeToken,
                foregroundRefreshToken: foregroundRefreshToken
            )
            .tint(MonoTheme.primaryText)
            .onOpenURL { url in
                if let targetURL = MonobrowseDeepLink.extractTargetURL(from: url) {
                    incomingURL = targetURL
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                handleScenePhaseChange(newPhase)
            }
        }
    }

    @MainActor
    private func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .background, .inactive:
            budgetManager.handleAppDidEnterBackground()

        case .active:
            budgetManager.refreshDailyResetIfNeeded()

            let shouldWipeSession = budgetManager.handleAppWillEnterForeground()
            if shouldWipeSession {
                webController.teardownAndWipe()
                backgroundWipeToken += 1
            } else {
                foregroundRefreshToken += 1
            }

            if let pendingSharedURL = PendingSharedLinkStore.consumePendingURL() {
                incomingURL = pendingSharedURL
            }

        @unknown default:
            break
        }
    }
}
