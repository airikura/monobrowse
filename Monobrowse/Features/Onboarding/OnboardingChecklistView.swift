import SwiftUI
import UIKit

/// Interactive monochrome checklist guiding the user through the Screen Time
/// companion steps that prevent escaping Monobrowse via Safari or App Store installs.
public struct OnboardingChecklistView: View {
    public struct Step: Identifiable, Sendable {
        public let id: String
        public let number: Int
        public let title: String
        public let detail: String
        public let isOptional: Bool
    }

    private static let defaultsKey = "monobrowse.onboarding.completedSteps"

    private static let steps: [Step] = [
        Step(
            id: "disable_safari",
            number: 1,
            title: "Disable Safari",
            detail: "Settings → Screen Time → Content & Privacy Restrictions → Allowed Apps & Features → Safari OFF.",
            isOptional: false
        ),
        Step(
            id: "set_screentime_passcode",
            number: 2,
            title: "Set a Screen Time Passcode",
            detail: "Use a passcode held by a trusted person or stored in a physical lockbox so restrictions cannot be undone on impulse.",
            isOptional: false
        ),
        Step(
            id: "restrict_app_installs",
            number: 3,
            title: "Restrict App Store Installs",
            detail: "Settings → Screen Time → Content & Privacy Restrictions → iTunes & App Store Purchases → Installing Apps → Don't Allow.",
            isOptional: false
        ),
        Step(
            id: "share_and_default_browser",
            number: 4,
            title: "Share Sheet & Default Browser",
            detail: "Optional: Add \"Open in Monobrowse\" to your Share Sheet favorites, or set Monobrowse as your Default Browser App in Settings once enabled.",
            isOptional: true
        )
    ]

    @Environment(\.dismiss) private var dismiss
    @State private var completedIDs: Set<String>
    private let onDismiss: (() -> Void)?

    public init(onDismiss: (() -> Void)? = nil) {
        self.onDismiss = onDismiss
        let stored = UserDefaults.standard.stringArray(forKey: Self.defaultsKey) ?? []
        _completedIDs = State(initialValue: Set(stored))
    }

    private var completedRequiredCount: Int {
        Self.steps.filter { !$0.isOptional && completedIDs.contains($0.id) }.count
    }

    private var totalRequiredCount: Int {
        Self.steps.filter { !$0.isOptional }.count
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerSection

                    VStack(spacing: 12) {
                        ForEach(Self.steps) { step in
                            stepRow(step)
                        }
                    }

                    openSettingsButton

                    Text("Monobrowse enforces your 20-minute daily budget inside the app. iOS Screen Time closes the escape hatches.")
                        .font(.footnote)
                        .foregroundStyle(MonoTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .padding(.horizontal, MonoTheme.horizontalPadding)
                .padding(.vertical, 16)
            }
            .background(MonoTheme.background.ignoresSafeArea())
            .navigationTitle("Setup Guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        close()
                    }
                    .foregroundStyle(MonoTheme.primaryText)
                }
            }
        }
        .tint(MonoTheme.primaryText)
        .transaction { $0.animation = nil }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Screen Time Companion Setup")
                .font(.headline)
                .foregroundStyle(MonoTheme.primaryText)

            Text("Complete these three iOS settings so Monobrowse is your only mobile browser.")
                .font(.subheadline)
                .foregroundStyle(MonoTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Text("\(completedRequiredCount) of \(totalRequiredCount) required steps completed")
                .font(MonoTheme.timerFont)
                .foregroundStyle(MonoTheme.secondaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.pillCornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: MonoTheme.pillCornerRadius)
                        .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
                )
        }
    }

    private func stepRow(_ step: Step) -> some View {
        let isCompleted = completedIDs.contains(step.id)

        return Button {
            toggleStep(step.id)
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: isCompleted ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(MonoTheme.primaryText)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("\(step.number). \(step.title)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(MonoTheme.primaryText)
                            .strikethrough(isCompleted, color: MonoTheme.secondaryText)

                        if step.isOptional {
                            Text("OPTIONAL")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(MonoTheme.secondaryText)
                        }
                    }

                    Text(step.detail)
                        .font(.footnote)
                        .foregroundStyle(MonoTheme.secondaryText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MonoTheme.surface, in: RoundedRectangle(cornerRadius: MonoTheme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: MonoTheme.cornerRadius)
                    .stroke(MonoTheme.hairlineBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(step.title), \(isCompleted ? "completed" : "not completed")")
    }

    private var openSettingsButton: some View {
        Button {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        } label: {
            HStack {
                Image(systemName: "gearshape")
                Text("Open iOS Settings")
                    .font(.subheadline.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .foregroundStyle(MonoTheme.buttonForeground)
            .background(MonoTheme.buttonBackground, in: RoundedRectangle(cornerRadius: MonoTheme.cornerRadius))
        }
        .buttonStyle(.plain)
    }

    private func toggleStep(_ id: String) {
        if completedIDs.contains(id) {
            completedIDs.remove(id)
        } else {
            completedIDs.insert(id)
        }
        UserDefaults.standard.set(Array(completedIDs).sorted(), forKey: Self.defaultsKey)
    }

    private func close() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }
}
