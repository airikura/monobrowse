import SwiftUI

/// Active ephemeral single-tab monochrome browser screen.
/// Minimalist chrome: top monospace status pill + bottom `[Back] [URL] [Reload] [Close]`.
public struct BrowserSessionView: View {
    public let budgetManager: BudgetManager
    public let webController: WebSessionController
    public let onClose: () -> Void

    @State private var addressBarText: String = ""
    @FocusState private var isAddressBarFocused: Bool

    public init(
        budgetManager: BudgetManager,
        webController: WebSessionController,
        onClose: @escaping () -> Void
    ) {
        self.budgetManager = budgetManager
        self.webController = webController
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            topStatusBar

            if webController.isLoading {
                loadingProgressBar
            }

            if let warningText = budgetManager.warningLevel.bannerText {
                warningBanner(warningText)
            }

            contentArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomChromeBar
        }
        .background(MonoTheme.background.ignoresSafeArea())
        .onAppear {
            syncAddressBarFromController()
        }
        .onChange(of: webController.urlInputText) { _, _ in
            if !isAddressBarFocused {
                syncAddressBarFromController()
            }
        }
        .onChange(of: webController.currentURL) { _, _ in
            if !isAddressBarFocused {
                syncAddressBarFromController()
            }
        }
        .transaction { $0.animation = nil }
    }

    private var topStatusBar: some View {
        HStack {
            Spacer()

            Text(
                "Session \(BudgetManager.formatMMSS(budgetManager.sessionRemainingSeconds)) | Daily \(BudgetManager.formatMMSS(budgetManager.dailyRemainingSeconds))"
            )
            .font(MonoTheme.timerFont)
            .foregroundStyle(MonoTheme.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.pillCornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: MonoTheme.pillCornerRadius)
                    .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
            )
            .accessibilityIdentifier("sessionStatusPill")

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(MonoTheme.background)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(MonoTheme.hairlineBorder)
                .frame(height: 1)
        }
    }

    private var loadingProgressBar: some View {
        GeometryReader { proxy in
            let progress = min(max(webController.estimatedProgress, 0.05), 1.0)
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(MonoTheme.surface)
                Rectangle()
                    .fill(MonoTheme.primaryText)
                    .frame(width: proxy.size.width * progress)
            }
        }
        .frame(height: 2)
    }

    private func warningBanner(_ text: String) -> some View {
        HStack {
            Spacer()
            Text(text)
                .font(MonoTheme.timerBodyFont.weight(.medium))
                .foregroundStyle(MonoTheme.warningForeground)
            Spacer()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .background(MonoTheme.warningSurface)
        .accessibilityIdentifier("sessionWarningBanner")
    }

    @ViewBuilder
    private var contentArea: some View {
        if let blockedHost = webController.blockedDomainHost {
            blockedDomainView(host: blockedHost)
        } else {
            ZStack(alignment: .top) {
                MonochromeWebView(controller: webController)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(MonoTheme.background)

                if let errorMessage = webController.errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(MonoTheme.primaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(MonoTheme.surface)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(MonoTheme.hairlineBorder)
                                .frame(height: 1)
                        }
                }
            }
        }
    }

    private func blockedDomainView(host: String) -> some View {
        VStack(spacing: 16) {
            Spacer()

            Image(systemName: "hand.raised")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(MonoTheme.primaryText)

            Text("Blocked for focus")
                .font(.title3.weight(.semibold))
                .foregroundStyle(MonoTheme.primaryText)

            Text(host)
                .font(MonoTheme.timerBodyFont)
                .foregroundStyle(MonoTheme.secondaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.pillCornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: MonoTheme.pillCornerRadius)
                        .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
                )

            Text("This domain is on the infinite-scroll blocklist.")
                .font(.footnote)
                .foregroundStyle(MonoTheme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button(action: closeSession) {
                Text("Back to Home")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MonoTheme.buttonForeground)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(MonoTheme.buttonBackground, in: RoundedRectangle(cornerRadius: MonoTheme.cornerRadius))
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            .accessibilityIdentifier("blockedBackToHomeButton")

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MonoTheme.background)
        .accessibilityIdentifier("blockedForFocusView")
    }

    private var bottomChromeBar: some View {
        HStack(spacing: 8) {
            Button {
                isAddressBarFocused = false
                webController.goBack()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.medium))
                    .foregroundStyle(
                        webController.canGoBack
                            ? MonoTheme.primaryText
                            : MonoTheme.secondaryText.opacity(0.45)
                    )
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!webController.canGoBack)
            .accessibilityLabel("Back")
            .accessibilityIdentifier("browserBackButton")

            TextField(
                "",
                text: $addressBarText,
                prompt: Text(webController.searchEngine == .urlOnly ? "Enter URL" : "URL or search")
                    .foregroundStyle(MonoTheme.secondaryText)
            )
            .font(.subheadline)
            .foregroundStyle(MonoTheme.primaryText)
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            .submitLabel(.go)
            .focused($isAddressBarFocused)
            .onSubmit {
                submitAddressBar()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(
                        isAddressBarFocused ? MonoTheme.primaryText : MonoTheme.hairlineBorder,
                        lineWidth: 1
                    )
            )
            .accessibilityIdentifier("browserURLTextField")

            Button {
                isAddressBarFocused = false
                webController.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.body.weight(.medium))
                    .foregroundStyle(MonoTheme.primaryText)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reload")
            .accessibilityIdentifier("browserReloadButton")

            Button(action: closeSession) {
                Image(systemName: "xmark")
                    .font(.body.weight(.medium))
                    .foregroundStyle(MonoTheme.primaryText)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close session")
            .accessibilityIdentifier("browserCloseButton")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(MonoTheme.background)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(MonoTheme.hairlineBorder)
                .frame(height: 1)
        }
    }

    private func submitAddressBar() {
        let trimmed = addressBarText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isAddressBarFocused = false
        webController.load(input: trimmed)
    }

    private func syncAddressBarFromController() {
        if !webController.urlInputText.isEmpty {
            addressBarText = webController.urlInputText
        } else if let currentURL = webController.currentURL {
            addressBarText = currentURL.absoluteString
        }
    }

    private func closeSession() {
        isAddressBarFocused = false
        webController.teardownAndWipe()
        budgetManager.endSession()
        onClose()
    }
}
