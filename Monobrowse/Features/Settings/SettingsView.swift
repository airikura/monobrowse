import SwiftUI

/// Strict monochrome settings screen.
/// Daily and session budgets are read-only (locked against self-sabotage).
public struct SettingsView: View {
    public let webController: WebSessionController
    public let onOpenSetupGuide: () -> Void
    private let onDismiss: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingBlocklistLock = false

    public init(
        webController: WebSessionController,
        onOpenSetupGuide: @escaping () -> Void,
        onDismiss: (() -> Void)? = nil
    ) {
        self.webController = webController
        self.onOpenSetupGuide = onOpenSetupGuide
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    dailyBudgetSection
                    searchEngineSection
                    blocklistSection
                    onboardingSection
                }
                .padding(.horizontal, MonoTheme.horizontalPadding)
                .padding(.vertical, 16)
            }
            .background(MonoTheme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        close()
                    }
                    .foregroundStyle(MonoTheme.primaryText)
                }
            }
            .alert("Lock Blocklist On?", isPresented: $isConfirmingBlocklistLock) {
                Button("Cancel", role: .cancel) {}
                Button("Lock On") {
                    webController.lockBlocklistOn()
                }
            } message: {
                Text("Once locked on, the infinite-scroll blocklist cannot be disabled inside Monobrowse.")
            }
        }
        .tint(MonoTheme.primaryText)
        .transaction { $0.animation = nil }
    }

    // MARK: - Daily Budget (Read-Only)

    private var dailyBudgetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("DAILY BUDGET")

            VStack(spacing: 0) {
                readOnlyRow(
                    title: "Daily Allowance",
                    value: "20 minutes / day (resets 4:00 AM)"
                )

                Divider()
                    .overlay(MonoTheme.hairlineBorder)

                readOnlyRow(
                    title: "Session Auto-Close",
                    value: "5 minutes / session"
                )
            }
            .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: MonoTheme.cornerRadius)
                    .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
            )

            Text("Budgets are fixed and read-only to prevent impulsive self-sabotage.")
                .font(.caption)
                .foregroundStyle(MonoTheme.secondaryText)
        }
    }

    private func readOnlyRow(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(MonoTheme.primaryText)
                Spacer()
                Image(systemName: "lock")
                    .font(.caption)
                    .foregroundStyle(MonoTheme.secondaryText)
                    .accessibilityHidden(true)
            }

            Text(value)
                .font(MonoTheme.timerBodyFont)
                .foregroundStyle(MonoTheme.secondaryText)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Search Engine

    private var searchEngineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("SEARCH ENGINE")

            VStack(spacing: 0) {
                ForEach(Array(SearchEngineOption.allCases.enumerated()), id: \.element.id) { index, option in
                    if index > 0 {
                        Divider()
                            .overlay(MonoTheme.hairlineBorder)
                    }

                    Button {
                        webController.setSearchEngine(option)
                    } label: {
                        HStack {
                            Text(option.displayName)
                                .font(.subheadline)
                                .foregroundStyle(MonoTheme.primaryText)

                            Spacer()

                            if webController.searchEngine == option {
                                Image(systemName: "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(MonoTheme.primaryText)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.displayName)
                    .accessibilityAddTraits(webController.searchEngine == option ? [.isSelected] : [])
                }
            }
            .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: MonoTheme.cornerRadius)
                    .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
            )

            Text("Autocomplete and live search suggestions are permanently disabled.")
                .font(.caption)
                .foregroundStyle(MonoTheme.secondaryText)
        }
    }

    // MARK: - Infinite-Scroll Blocklist

    private var blocklistSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("INFINITE-SCROLL BLOCKLIST")

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Block Infinite-Scroll Sites")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(MonoTheme.primaryText)

                        Text(
                            webController.isBlocklistLocked
                                ? "Permanently locked on"
                                : (webController.isBlocklistEnabled ? "Active" : "Disabled")
                        )
                        .font(.caption)
                        .foregroundStyle(MonoTheme.secondaryText)
                    }

                    Spacer()

                    if webController.isBlocklistLocked {
                        HStack(spacing: 5) {
                            Image(systemName: "lock.fill")
                                .font(.caption)
                            Text("Locked")
                                .font(MonoTheme.timerFont)
                        }
                        .foregroundStyle(MonoTheme.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(MonoTheme.background, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
                        )
                    } else {
                        monochromeSwitch(
                            isOn: webController.isBlocklistEnabled,
                            action: {
                                webController.setBlocklistEnabled(!webController.isBlocklistEnabled)
                            }
                        )
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                if !webController.isBlocklistLocked {
                    Divider()
                        .overlay(MonoTheme.hairlineBorder)

                    Button {
                        isConfirmingBlocklistLock = true
                    } label: {
                        HStack {
                            Image(systemName: "lock")
                                .font(.subheadline)
                            Text("Lock Blocklist On")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                        }
                        .foregroundStyle(MonoTheme.primaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lockBlocklistOnButton")
                }

                Divider()
                    .overlay(MonoTheme.hairlineBorder)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Blocked domains (including subdomains)")
                        .font(.caption)
                        .foregroundStyle(MonoTheme.secondaryText)

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(minimum: 110), alignment: .leading),
                            GridItem(.flexible(minimum: 110), alignment: .leading)
                        ],
                        alignment: .leading,
                        spacing: 6
                    ) {
                        ForEach(DomainBlocklist.blockedDomains, id: \.self) { domain in
                            Text(domain)
                                .font(MonoTheme.timerFont)
                                .foregroundStyle(MonoTheme.primaryText)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: MonoTheme.cornerRadius)
                    .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
            )
        }
    }

    // MARK: - Onboarding Checklist

    private var onboardingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("SCREEN TIME SETUP")

            Button {
                onOpenSetupGuide()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.shield")
                        .font(.body)
                    Text("Open Setup Checklist")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MonoTheme.secondaryText)
                }
                .foregroundStyle(MonoTheme.primaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
                .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: MonoTheme.cornerRadius)
                        .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settingsSetupChecklistButton")
        }
    }

    // MARK: - Helpers

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(.caption2, design: .monospaced).weight(.semibold))
            .foregroundStyle(MonoTheme.secondaryText)
            .padding(.leading, 4)
    }

    /// Strict monochrome toggle switch (avoids default iOS accent tint or white-on-white dark-mode thumb).
    private func monochromeSwitch(isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? MonoTheme.buttonBackground : MonoTheme.background)
                    .overlay(
                        Capsule()
                            .stroke(isOn ? MonoTheme.buttonBackground : MonoTheme.hairlineBorder, lineWidth: 1)
                    )
                    .frame(width: 46, height: 28)

                Circle()
                    .fill(isOn ? MonoTheme.buttonForeground : MonoTheme.secondaryText)
                    .frame(width: 22, height: 22)
                    .padding(3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Infinite-Scroll Blocklist")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityIdentifier("blocklistToggle")
    }

    private func close() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }
}
