import XCTest
@testable import Monobrowse

final class PaywallAndQRTests: XCTestCase {

    // MARK: - QRPayloadParser Tests

    func testQRPayloadParserAcceptsValidHTTPAndHTTPSURLs() {
        let httpsURL = QRPayloadParser.extractWebURL(from: "https://menu.example.com/lunch?table=4")
        XCTAssertEqual(httpsURL?.absoluteString, "https://menu.example.com/lunch?table=4")

        let httpURL = QRPayloadParser.extractWebURL(from: "http://parking.local:8080/pay")
        XCTAssertEqual(httpURL?.absoluteString, "http://parking.local:8080/pay")

        let uppercaseScheme = QRPayloadParser.extractWebURL(from: "HTTPS://EXAMPLE.COM/ticket")
        XCTAssertEqual(uppercaseScheme?.scheme?.lowercased(), "https")
        XCTAssertEqual(uppercaseScheme?.host?.lowercased(), "example.com")
    }

    func testQRPayloadParserTrimsWhitespaceAndNewlines() {
        let padded = QRPayloadParser.extractWebURL(from: "  \n\t https://example.org/check-in?id=99 \r\n ")
        XCTAssertEqual(padded?.absoluteString, "https://example.org/check-in?id=99")
    }

    func testQRPayloadParserRejectsNonHTTPSSchemesAndInvalidPayloads() {
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "javascript:alert(1)"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "tel:+15551234567"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "mailto:support@example.com"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "data:text/html,<h1>Hi</h1>"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "file:///etc/passwd"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "sms:+15551234567"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "WIFI:T:WPA;S:Cafe;P:password;;"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "just plain text"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "example.com"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "https://"))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "   "))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: ""))
        XCTAssertNil(QRPayloadParser.extractWebURL(from: "https://example.com/path with spaces"))
    }

    // MARK: - FrictionGateLogic Tests

    func testFrictionGateHoldCompletesAtFiveSeconds() {
        var gate = FrictionGateLogic()
        XCTAssertEqual(gate.requiredHoldDuration, MonobrowseConstants.holdToConfirmSeconds, accuracy: 0.001)
        XCTAssertEqual(gate.holdProgress, 0.0, accuracy: 0.0001)
        XCTAssertFalse(gate.isHoldCompleted)
        XCTAssertFalse(gate.isUnlocked(for: .hold))

        gate.beginHold(at: 100.0)
        XCTAssertTrue(gate.isHolding)

        let atTwoPointFive = gate.updateHold(at: 102.5)
        XCTAssertFalse(atTwoPointFive)
        XCTAssertEqual(gate.holdProgress, 0.5, accuracy: 0.001)
        XCTAssertFalse(gate.isHoldCompleted)

        let atFourPointNine = gate.updateHold(at: 104.9)
        XCTAssertFalse(atFourPointNine)
        XCTAssertEqual(gate.holdProgress, 0.98, accuracy: 0.001)
        XCTAssertFalse(gate.isHoldCompleted)

        let atFive = gate.updateHold(at: 105.0)
        XCTAssertTrue(atFive)
        XCTAssertEqual(gate.holdProgress, 1.0, accuracy: 0.0001)
        XCTAssertTrue(gate.isHoldCompleted)
        XCTAssertFalse(gate.isHolding)
        XCTAssertTrue(gate.isUnlocked(for: .hold))
    }

    func testFrictionGateEarlyReleaseResetsProgressToZero() {
        var gate = FrictionGateLogic()
        gate.beginHold(at: 200.0)

        let completed = gate.updateHold(at: 203.5)
        XCTAssertFalse(completed)
        XCTAssertEqual(gate.holdProgress, 0.7, accuracy: 0.001)

        gate.endHoldEarly()
        XCTAssertFalse(gate.isHolding)
        XCTAssertNil(gate.holdStartTime)
        XCTAssertEqual(gate.holdProgress, 0.0, accuracy: 0.0001)
        XCTAssertFalse(gate.isHoldCompleted)
        XCTAssertFalse(gate.isUnlocked(for: .hold))
    }

    func testFrictionGateTypedConfirmationRequiresExactPhrase() {
        var gate = FrictionGateLogic()
        XCTAssertEqual(gate.requiredPhrase, MonobrowseConstants.typedConfirmationPhrase)
        XCTAssertEqual(gate.requiredPhrase, "I need this")
        XCTAssertFalse(gate.isTypedPhraseValid)
        XCTAssertFalse(gate.isUnlocked(for: .typePhrase))

        gate.typedInput = "i need this"
        XCTAssertFalse(gate.isTypedPhraseValid, "Case mismatch must not unlock")

        gate.typedInput = "I need this "
        XCTAssertFalse(gate.isTypedPhraseValid, "Trailing whitespace must not unlock")

        gate.typedInput = "I need"
        XCTAssertFalse(gate.isTypedPhraseValid, "Partial phrase must not unlock")

        gate.typedInput = "I need this"
        XCTAssertTrue(gate.isTypedPhraseValid)
        XCTAssertTrue(gate.isUnlocked(for: .typePhrase))
    }

    // MARK: - PaywallStore Initial State & Wiring Tests

    @MainActor
    func testPaywallStoreInitialStateAndProductIDWiring() {
        let store = PaywallStore(startTransactionListener: false)

        XCTAssertEqual(store.productID, MonobrowseConstants.overrideProductID)
        XCTAssertEqual(store.productID, "com.airikura.monobrowse.override.10min")
        XCTAssertNil(store.product)
        XCTAssertEqual(store.displayPrice, "$1.99")
        XCTAssertFalse(store.isLoadingProduct)
        XCTAssertFalse(store.isPurchasing)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.lastPurchaseDate)
    }
}
