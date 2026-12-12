import Foundation
import SwiftUI
import UIKit

/// User-selectable friction gate modes guarding impulse override purchases.
public enum FrictionGateMode: String, CaseIterable, Identifiable, Sendable {
    case hold
    case typePhrase

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hold:
            return "Hold 5s"
        case .typePhrase:
            return "Type Phrase"
        }
    }
}

/// Pure, deterministic state machine for the impulse-buy friction gate.
/// Supports both continuous 5-second press-and-hold and exact typed confirmation.
public struct FrictionGateLogic: Sendable, Equatable {
    public let requiredHoldDuration: TimeInterval
    public let requiredPhrase: String

    public private(set) var isHolding: Bool = false
    public private(set) var holdStartTime: TimeInterval?
    public private(set) var holdProgress: Double = 0.0
    public private(set) var isHoldCompleted: Bool = false
    public var typedInput: String = ""

    public init(
        requiredHoldDuration: TimeInterval = MonobrowseConstants.holdToConfirmSeconds,
        requiredPhrase: String = MonobrowseConstants.typedConfirmationPhrase
    ) {
        self.requiredHoldDuration = max(0, requiredHoldDuration)
        self.requiredPhrase = requiredPhrase
    }

    public mutating func beginHold(at timestamp: TimeInterval) {
        isHolding = true
        holdStartTime = timestamp
        holdProgress = 0.0
        isHoldCompleted = false
    }

    /// Advances the hold progress based on monotonic timestamp.
    /// Returns `true` when the full required hold duration has been reached.
    @discardableResult
    public mutating func updateHold(at timestamp: TimeInterval) -> Bool {
        guard isHolding, let start = holdStartTime else {
            return isHoldCompleted
        }

        let elapsed = max(0, timestamp - start)
        if requiredHoldDuration <= 0 {
            holdProgress = 1.0
            isHoldCompleted = true
            isHolding = false
            return true
        }

        let clampedProgress = min(1.0, elapsed / requiredHoldDuration)
        holdProgress = clampedProgress

        if elapsed >= requiredHoldDuration {
            isHoldCompleted = true
            isHolding = false
            return true
        }

        return false
    }

    /// Resets hold progress back to 0 when the user releases before completion.
    public mutating func endHoldEarly() {
        if !isHoldCompleted {
            isHolding = false
            holdStartTime = nil
            holdProgress = 0.0
        }
    }

    /// Resets all hold state (e.g. after a purchase attempt finishes or cancels).
    public mutating func resetHold() {
        isHolding = false
        holdStartTime = nil
        holdProgress = 0.0
        isHoldCompleted = false
    }

    /// Remaining seconds while holding, clamped to `[0, requiredHoldDuration]`.
    public var remainingHoldSeconds: TimeInterval {
        max(0, requiredHoldDuration * (1.0 - holdProgress))
    }

    /// Strict exact-match check against `requiredPhrase` ("I need this").
    public var isTypedPhraseValid: Bool {
        Self.matchesConfirmationPhrase(typedInput, required: requiredPhrase)
    }

    public func isUnlocked(for mode: FrictionGateMode) -> Bool {
        switch mode {
        case .hold:
            return isHoldCompleted
        case .typePhrase:
            return isTypedPhraseValid
        }
    }

    public static func matchesConfirmationPhrase(
        _ input: String,
        required: String = MonobrowseConstants.typedConfirmationPhrase
    ) -> Bool {
        input == required
    }
}

/// Strict monochrome Hard Lockout Screen displayed when the daily budget reaches 00:00.
public struct FrictionPaywallView: View {
    private let budgetManager: BudgetManager
    private let paywallStore: PaywallStore
    private let onOverrideGranted: () -> Void

    @State private var selectedMode: FrictionGateMode = .hold
    @State private var gateLogic = FrictionGateLogic()
    @State private var holdLoopTask: Task<Void, Never>?

    public init(
        budgetManager: BudgetManager,
        paywallStore: PaywallStore,
        onOverrideGranted: @escaping () -> Void
    ) {
        self.budgetManager = budgetManager
        self.paywallStore = paywallStore
        self.onOverrideGranted = onOverrideGranted
    }

    public var body: some View {
        ZStack {
            Palette.background
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 28) {
                    headerSection
                    statusSection
                    frictionGateSection
                    if let errorMessage = paywallStore.errorMessage {
                        feedbackBanner(errorMessage)
                    }
                    footerNote
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 40)
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .tint(Palette.primaryText)
        .task {
            paywallStore.onVerifiedOverride = {
                budgetManager.creditPaidOverride(seconds: MonobrowseConstants.overrideBonusSeconds)
                onOverrideGranted()
            }
            await paywallStore.loadProducts()
        }
        .onDisappear {
            cancelHoldLoop(resetProgress: true)
        }
    }

    // MARK: - Sections

    private var headerSection: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Palette.primaryText)
                .accessibilityHidden(true)

            Text("Daily Limit Reached")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Palette.primaryText)
                .multilineTextAlignment(.center)

            Text("00:00 remaining")
                .font(.system(.subheadline, design: .monospaced).monospacedDigit())
                .foregroundStyle(Palette.secondaryText)
        }
        .padding(.top, 12)
    }

    private var statusSection: some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                let countdown = BudgetManager.formatCountdown(budgetManager.secondsUntilDailyReset)
                statusRow(
                    label: "Next reset (4:00 AM)",
                    value: countdown
                )
            }

            Divider()
                .overlay(Palette.border)

            statusRow(
                label: "Overrides used today",
                value: "\(budgetManager.overridesUsedToday)"
            )
        }
        .background(Palette.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func statusRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Palette.secondaryText)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(.subheadline, design: .monospaced).monospacedDigit().weight(.medium))
                .foregroundStyle(Palette.primaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var frictionGateSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Need 10 Extra Minutes?")
                    .font(.headline)
                    .foregroundStyle(Palette.primaryText)

                Text("Confirm deliberately to purchase a single 10-minute override for \(paywallStore.displayPrice). Unused override time expires at 4:00 AM.")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            modeSelector

            switch selectedMode {
            case .hold:
                holdGateView
            case .typePhrase:
                typedPhraseGateView
            }

            if paywallStore.isPurchasing {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(Palette.primaryText)
                    Text("Processing purchase…")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 4)
            }
        }
        .padding(18)
        .background(Palette.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var modeSelector: some View {
        HStack(spacing: 6) {
            ForEach(FrictionGateMode.allCases) { mode in
                let isSelected = selectedMode == mode
                Button {
                    if selectedMode != mode {
                        cancelHoldLoop(resetProgress: true)
                        selectedMode = mode
                    }
                } label: {
                    Text(mode.title)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(isSelected ? Palette.buttonForeground : Palette.primaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(isSelected ? Palette.buttonBackground : Palette.background)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(Palette.border, lineWidth: isSelected ? 0 : 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(paywallStore.isPurchasing)
            }
        }
    }

    private var holdGateView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Press and hold continuously for 5 seconds to purchase +10 min (\(paywallStore.displayPrice)). Releasing early resets progress.")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            let holdButtonLabel: String = {
                if paywallStore.isPurchasing {
                    return "Purchasing…"
                } else if gateLogic.isHolding {
                    return String(format: "Keep holding… %.1fs", gateLogic.remainingHoldSeconds)
                } else {
                    return "Hold 5s to Unlock +10 Min (\(paywallStore.displayPrice))"
                }
            }()

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Palette.background)

                GeometryReader { proxy in
                    Rectangle()
                        .fill(Palette.primaryText)
                        .frame(width: max(0, proxy.size.width * gateLogic.holdProgress))
                }

                Text(holdButtonLabel)
                    .font(.system(.subheadline, design: .monospaced).monospacedDigit().weight(.medium))
                    .foregroundStyle(gateLogic.holdProgress > 0.5 ? Palette.buttonForeground : Palette.primaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 12)
                    .minimumScaleFactor(0.85)
                    .lineLimit(1)
            }
            .frame(height: 52)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Palette.primaryText, lineWidth: 1.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !paywallStore.isPurchasing else { return }
                        if !gateLogic.isHolding && !gateLogic.isHoldCompleted {
                            startHoldLoop()
                        }
                    }
                    .onEnded { _ in
                        if !gateLogic.isHoldCompleted {
                            cancelHoldLoop(resetProgress: true)
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Hold for 5 seconds to purchase 10 extra minutes for \(paywallStore.displayPrice)")
            .accessibilityValue("\(Int(gateLogic.holdProgress * 100)) percent")

            // Stark monochrome progress bar underneath for crisp visual feedback
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Palette.background)
                    Rectangle()
                        .fill(Palette.primaryText)
                        .frame(width: max(0, proxy.size.width * gateLogic.holdProgress))
                }
            }
            .frame(height: 4)
            .overlay(Rectangle().stroke(Palette.border, lineWidth: 0.5))
        }
    }

    private var typedPhraseGateView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Type \"\(MonobrowseConstants.typedConfirmationPhrase)\" exactly to unlock the purchase button.")
                .font(.caption)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            TextField(MonobrowseConstants.typedConfirmationPhrase, text: $gateLogic.typedInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(Palette.primaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .background(Palette.background)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(
                            gateLogic.isTypedPhraseValid ? Palette.primaryText : Palette.border,
                            lineWidth: gateLogic.isTypedPhraseValid ? 1.5 : 1
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .disabled(paywallStore.isPurchasing)

            Button {
                guard gateLogic.isTypedPhraseValid else { return }
                triggerOverridePurchase()
            } label: {
                Text("Unlock +10 Min (\(paywallStore.displayPrice))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(
                        gateLogic.isTypedPhraseValid ? Palette.buttonForeground : Palette.secondaryText
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(
                        gateLogic.isTypedPhraseValid ? Palette.buttonBackground : Palette.background
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(
                                gateLogic.isTypedPhraseValid ? Palette.primaryText : Palette.border,
                                lineWidth: 1
                            )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!gateLogic.isTypedPhraseValid || paywallStore.isPurchasing)
        }
    }

    private func feedbackBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(Palette.primaryText)
                .padding(.top, 1)
            Text(message)
                .font(.footnote)
                .foregroundStyle(Palette.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Palette.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Palette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var footerNote: some View {
        Text("Monobrowse pauses until 4:00 AM local time.")
            .font(.caption)
            .foregroundStyle(Palette.secondaryText)
            .multilineTextAlignment(.center)
    }

    // MARK: - Hold Loop & Purchase Trigger

    private func startHoldLoop() {
        cancelHoldLoop(resetProgress: false)
        paywallStore.clearError()
        gateLogic.beginHold(at: ProcessInfo.processInfo.systemUptime)

        holdLoopTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard !Task.isCancelled else { return }

                let completed = gateLogic.updateHold(at: ProcessInfo.processInfo.systemUptime)
                if completed {
                    holdLoopTask = nil
                    triggerOverridePurchase()
                    return
                }
            }
        }
    }

    private func cancelHoldLoop(resetProgress: Bool) {
        holdLoopTask?.cancel()
        holdLoopTask = nil
        if resetProgress {
            gateLogic.endHoldEarly()
        }
    }

    private func triggerOverridePurchase() {
        Task { @MainActor in
            let purchased = await paywallStore.purchaseOverride {
                budgetManager.creditPaidOverride(seconds: MonobrowseConstants.overrideBonusSeconds)
                onOverrideGranted()
            }
            gateLogic.resetHold()
            if purchased {
                gateLogic.typedInput = ""
            }
        }
    }
}

// MARK: - Strict Monochrome Palette (PRD Hex Values Only)

private enum Palette {
    // Exact PRD grayscale palette: #000000, #1C1C1E, #8E8E93, #F2F2F7, #FFFFFF
    static let black = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
    static let darkGray = UIColor(red: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
    static let midGray = UIColor(red: 142 / 255, green: 142 / 255, blue: 147 / 255, alpha: 1)
    static let lightGray = UIColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
    static let white = UIColor(red: 1, green: 1, blue: 1, alpha: 1)

    static let background = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? black : white
    })

    static let surface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? darkGray : lightGray
    })

    static let primaryText = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? white : black
    })

    static let secondaryText = Color(midGray)

    static let border = Color(midGray.withAlphaComponent(0.35))

    static let buttonBackground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? white : black
    })

    static let buttonForeground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? black : white
    })
}
