import SwiftUI

/// Stark blank monochrome Home screen.
/// Zero Top Sites, zero history, zero bookmarks, zero news feed, zero autocomplete suggestions.
public struct HomeView: View {
    public let budgetManager: BudgetManager
    public let searchEngine: SearchEngineOption
    public let errorMessage: String?
    public let onSubmitInput: (String) -> Void
    public let onScanQR: () -> Void
    public let onOpenSettings: () -> Void
    public let onOpenSetupGuide: () -> Void

    @State private var urlInputText: String = ""
    @FocusState private var isURLFieldFocused: Bool

    public init(
        budgetManager: BudgetManager,
        searchEngine: SearchEngineOption,
        errorMessage: String?,
        onSubmitInput: @escaping (String) -> Void,
        onScanQR: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onOpenSetupGuide: @escaping () -> Void
    ) {
        self.budgetManager = budgetManager
        self.searchEngine = searchEngine
        self.errorMessage = errorMessage
        self.onSubmitInput = onSubmitInput
        self.onScanQR = onScanQR
        self.onOpenSettings = onOpenSettings
        self.onOpenSetupGuide = onOpenSetupGuide
    }

    public var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, MonoTheme.horizontalPadding)
                .padding(.top, 12)

            Spacer(minLength: 32)

            VStack(spacing: 16) {
                Text("Monobrowse")
                    .font(.system(.title3, design: .monospaced).weight(.medium))
                    .foregroundStyle(MonoTheme.primaryText)
                    .padding(.bottom, 8)

                urlInputBar

                if let errorMessage, !errorMessage.isEmpty {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(MonoTheme.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("homeErrorMessage")
                }

                scanQRButton
            }
            .padding(.horizontal, MonoTheme.horizontalPadding)

            Spacer(minLength: 32)

            Text("5-minute sessions · No history · Ephemeral")
                .font(.caption)
                .foregroundStyle(MonoTheme.secondaryText)
                .padding(.bottom, 20)
                .padding(.horizontal, MonoTheme.horizontalPadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MonoTheme.background.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture {
            isURLFieldFocused = false
        }
        .transaction { $0.animation = nil }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Text(homeBudgetPillText)
                .font(MonoTheme.timerFont)
                .foregroundStyle(MonoTheme.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.pillCornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: MonoTheme.pillCornerRadius)
                        .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
                )
                .accessibilityIdentifier("dailyBudgetPill")

            Spacer()

            Button(action: onOpenSetupGuide) {
                Image(systemName: "checkmark.shield")
                    .font(.body)
                    .foregroundStyle(MonoTheme.primaryText)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Setup Guide")
            .accessibilityIdentifier("setupGuideButton")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.body)
                    .foregroundStyle(MonoTheme.primaryText)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("settingsButton")
        }
    }

    private var urlInputBar: some View {
        HStack(spacing: 10) {
            Image(systemName: searchEngine == .urlOnly ? "globe" : "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(MonoTheme.secondaryText)

            TextField(
                "",
                text: $urlInputText,
                prompt: Text(searchEngine == .urlOnly ? "Enter URL" : "Enter URL or search")
                    .foregroundStyle(MonoTheme.secondaryText)
            )
            .font(.body)
            .foregroundStyle(MonoTheme.primaryText)
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            .submitLabel(.go)
            .focused($isURLFieldFocused)
            .onSubmit {
                submitCurrentInput()
            }
            .accessibilityIdentifier("homeURLTextField")

            if !urlInputText.isEmpty {
                Button {
                    urlInputText = ""
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MonoTheme.secondaryText)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear URL")

                Button(action: submitCurrentInput) {
                    Text("Go")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(MonoTheme.buttonForeground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(MonoTheme.buttonBackground, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("homeGoButton")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: MonoTheme.cornerRadius)
                .stroke(
                    isURLFieldFocused ? MonoTheme.primaryText : MonoTheme.hairlineBorder,
                    lineWidth: 1
                )
        )
    }

    private var scanQRButton: some View {
        Button {
            isURLFieldFocused = false
            onScanQR()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.body.weight(.medium))
                Text("Scan QR Code")
                    .font(.body.weight(.medium))
            }
            .foregroundStyle(MonoTheme.buttonForeground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(MonoTheme.buttonBackground, in: RoundedRectangle(cornerRadius: MonoTheme.cornerRadius))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("scanQRButton")
    }

    private var homeBudgetPillText: String {
        let dailyText = "Daily \(BudgetManager.formatMMSS(budgetManager.dailyRemainingSeconds))"
        if budgetManager.sessionRemainingSeconds < MonobrowseConstants.sessionLimitSeconds {
            return "Session \(BudgetManager.formatMMSS(budgetManager.sessionRemainingSeconds)) | \(dailyText)"
        }
        return dailyText
    }

    private func submitCurrentInput() {
        let trimmed = urlInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isURLFieldFocused = false
        onSubmitInput(trimmed)
    }
}
