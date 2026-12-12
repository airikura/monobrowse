import Foundation
import Observation
import StoreKit

/// StoreKit 2 manager for the consumable 10-minute Monobrowse daily budget override.
@MainActor
@Observable
public final class PaywallStore {
    public let productID: String
    public private(set) var product: Product?
    public private(set) var isLoadingProduct: Bool = false
    public private(set) var isPurchasing: Bool = false
    public private(set) var errorMessage: String?
    public private(set) var lastPurchaseDate: Date?

    /// Invoked on the main actor when an interrupted or background-approved override
    /// transaction arrives through `Transaction.updates` and passes verification.
    public var onVerifiedOverride: (@MainActor () -> Void)?

    public var displayPrice: String {
        product?.displayPrice ?? "$1.99"
    }

    @ObservationIgnored
    nonisolated(unsafe) private var transactionListenerTask: Task<Void, Never>?

    @ObservationIgnored
    private var processedTransactionIDs: Set<UInt64> = []

    public init(
        productID: String = MonobrowseConstants.overrideProductID,
        startTransactionListener: Bool = true,
        onVerifiedOverride: (@MainActor () -> Void)? = nil
    ) {
        self.productID = productID
        self.onVerifiedOverride = onVerifiedOverride
        if startTransactionListener {
            self.startListeningForTransactions()
        }
    }

    deinit {
        transactionListenerTask?.cancel()
    }

    /// Loads the consumable override product from App Store / StoreKit Configuration.
    public func loadProducts() async {
        guard !isLoadingProduct else { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }

        do {
            let fetched = try await Product.products(for: [productID])
            product = fetched.first(where: { $0.id == productID }) ?? fetched.first
            if product == nil {
                errorMessage = "Override product is currently unavailable."
            } else {
                errorMessage = nil
            }
        } catch {
            errorMessage = "Unable to load purchase options. Please try again."
        }
    }

    /// Initiates the StoreKit 2 purchase flow for the 10-minute override consumable.
    /// Grants time ONLY after cryptographic verification succeeds and the transaction is finished.
    public func purchaseOverride(onSuccess: @MainActor () -> Void) async -> Bool {
        guard !isPurchasing else { return false }
        isPurchasing = true
        errorMessage = nil
        defer { isPurchasing = false }

        if product == nil {
            await loadProducts()
        }

        guard let activeProduct = product else {
            if errorMessage == nil {
                errorMessage = "Override product is currently unavailable."
            }
            return false
        }

        do {
            let result = try await activeProduct.purchase()
            switch result {
            case .success(let verificationResult):
                switch verificationResult {
                case .verified(let transaction):
                    guard transaction.productID == productID, transaction.revocationDate == nil else {
                        errorMessage = "Transaction did not match the requested override."
                        return false
                    }
                    processedTransactionIDs.insert(transaction.id)
                    await transaction.finish()
                    lastPurchaseDate = transaction.purchaseDate
                    errorMessage = nil
                    onSuccess()
                    return true

                case .unverified(_, _):
                    errorMessage = "Purchase could not be verified. No time was added."
                    return false
                }

            case .userCancelled:
                errorMessage = "Purchase cancelled."
                return false

            case .pending:
                errorMessage = "Purchase is pending approval. Time will unlock once approved."
                return false

            @unknown default:
                errorMessage = "Purchase could not be completed."
                return false
            }
        } catch {
            errorMessage = "Purchase failed: \(error.localizedDescription)"
            return false
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    private func startListeningForTransactions() {
        transactionListenerTask?.cancel()
        transactionListenerTask = Task { [weak self] in
            for await verificationResult in StoreKit.Transaction.updates {
                guard !Task.isCancelled else { return }
                guard let self else { return }
                await self.handleTransactionUpdate(verificationResult)
            }
        }
    }

    private func handleTransactionUpdate(_ result: VerificationResult<StoreKit.Transaction>) async {
        switch result {
        case .verified(let transaction):
            guard transaction.productID == productID else { return }

            if transaction.revocationDate != nil {
                await transaction.finish()
                return
            }

            if processedTransactionIDs.contains(transaction.id) {
                await transaction.finish()
                return
            }

            processedTransactionIDs.insert(transaction.id)
            await transaction.finish()
            lastPurchaseDate = transaction.purchaseDate
            errorMessage = nil
            onVerifiedOverride?()

        case .unverified(_, _):
            errorMessage = "An incoming transaction failed verification."
        }
    }
}
