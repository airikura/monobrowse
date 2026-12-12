import Foundation
import UIKit
import UniformTypeIdentifiers

/// Monochrome Share Sheet extension ("Open in Monobrowse") that extracts an `http`/`https`
/// URL from shared web links or plain text and hands it off to the Monobrowse host app.
@MainActor
public final class ShareViewController: UIViewController {
    private let cardView = UIView()
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let urlLabel = UILabel()
    private let openButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)

    private var extractedURL: URL?

    // Strict monochrome palette matching Monobrowse PRD.
    private static let adaptiveBackground = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }

    private static let adaptiveSurface = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1.0)
            : UIColor(red: 0xF2 / 255.0, green: 0xF2 / 255.0, blue: 0xF7 / 255.0, alpha: 1.0)
    }

    private static let adaptivePrimaryText = UIColor { traits in
        traits.userInterfaceStyle == .dark ? .white : .black
    }

    private static let adaptiveSecondaryText = UIColor(
        red: 0x8E / 255.0,
        green: 0x8E / 255.0,
        blue: 0x93 / 255.0,
        alpha: 1.0
    )

    public override func viewDidLoad() {
        super.viewDidLoad()
        configureMonochromeUI()
        Task { @MainActor in
            await resolveAndForwardSharedURL()
        }
    }

    private func configureMonochromeUI() {
        view.backgroundColor = Self.adaptiveBackground
        view.tintColor = Self.adaptivePrimaryText

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = Self.adaptiveSurface
        cardView.layer.cornerRadius = 12
        cardView.layer.borderWidth = 1
        cardView.layer.borderColor = Self.adaptiveSecondaryText.withAlphaComponent(0.35).cgColor
        view.addSubview(cardView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "Open in Monobrowse"
        titleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        titleLabel.textColor = Self.adaptivePrimaryText
        titleLabel.textAlignment = .center

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.text = "Preparing link..."
        statusLabel.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        statusLabel.textColor = Self.adaptiveSecondaryText
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0

        urlLabel.translatesAutoresizingMaskIntoConstraints = false
        urlLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        urlLabel.textColor = Self.adaptivePrimaryText
        urlLabel.textAlignment = .center
        urlLabel.numberOfLines = 3
        urlLabel.lineBreakMode = .byTruncatingMiddle
        urlLabel.isHidden = true

        openButton.translatesAutoresizingMaskIntoConstraints = false
        var buttonConfig = UIButton.Configuration.filled()
        buttonConfig.title = "Open Monobrowse"
        buttonConfig.baseBackgroundColor = Self.adaptivePrimaryText
        buttonConfig.baseForegroundColor = Self.adaptiveBackground
        buttonConfig.cornerStyle = .medium
        buttonConfig.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        openButton.configuration = buttonConfig
        openButton.addTarget(self, action: #selector(handleManualOpen), for: .touchUpInside)
        openButton.isHidden = true

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setTitle("Close", for: .normal)
        closeButton.setTitleColor(Self.adaptivePrimaryText, for: .normal)
        closeButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .regular)
        closeButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [
            titleLabel,
            statusLabel,
            urlLabel,
            openButton,
            closeButton
        ])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        cardView.addSubview(stack)

        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            cardView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            cardView.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -20)
        ])
    }

    private func resolveAndForwardSharedURL() async {
        guard let url = await extractWebURLFromContext() else {
            statusLabel.text = "No http or https link found."
            return
        }

        extractedURL = url
        urlLabel.text = url.absoluteString
        urlLabel.isHidden = false

        // Persist in App Group defaults first so Monobrowse can pick it up reliably
        // even if the host process restricts direct openURL invocation.
        PendingSharedLinkStore.savePendingURL(url)

        guard let deepLink = MonobrowseDeepLink.makeOpenURL(target: url) else {
            statusLabel.text = "Saved link. Switch to Monobrowse to open."
            return
        }

        let launched = await attemptOpenHostApp(deepLink)
        if launched {
            statusLabel.text = "Opening in Monobrowse..."
            completeExtension()
        } else {
            statusLabel.text = "Link queued. Tap Open Monobrowse or switch to Monobrowse."
            openButton.isHidden = false
        }
    }

    @objc private func handleManualOpen() {
        guard let url = extractedURL,
              let deepLink = MonobrowseDeepLink.makeOpenURL(target: url) else {
            completeExtension()
            return
        }
        PendingSharedLinkStore.savePendingURL(url)
        Task { @MainActor in
            _ = await attemptOpenHostApp(deepLink)
            completeExtension()
        }
    }

    @objc private func handleClose() {
        completeExtension()
    }

    private func completeExtension() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }

    private func attemptOpenHostApp(_ deepLink: URL) async -> Bool {
        if let context = extensionContext {
            let openedViaContext = await withCheckedContinuation { continuation in
                context.open(deepLink) { success in
                    continuation.resume(returning: success)
                }
            }
            if openedViaContext {
                return true
            }
        }

        return await openViaResponderChain(deepLink)
    }

    private func openViaResponderChain(_ deepLink: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                return await withCheckedContinuation { continuation in
                    application.open(deepLink, options: [:]) { success in
                        continuation.resume(returning: success)
                    }
                }
            }
            responder = current.next
        }
        return false
    }

    private func extractWebURLFromContext() async -> URL? {
        guard let inputItems = extensionContext?.inputItems as? [NSExtensionItem] else {
            return nil
        }

        let providers = inputItems.flatMap { $0.attachments ?? [] }

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = await loadURL(from: provider, typeIdentifier: UTType.url.identifier),
               MonobrowseDeepLink.isSupportedWebURL(url) {
                return url
            }
        }

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let url = await loadURL(from: provider, typeIdentifier: UTType.plainText.identifier),
               MonobrowseDeepLink.isSupportedWebURL(url) {
                return url
            }
        }

        return nil
    }

    private func loadURL(from provider: NSItemProvider, typeIdentifier: String) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                let resolved = Self.extractURL(fromLoadedItem: item)
                continuation.resume(returning: resolved)
            }
        }
    }

    private nonisolated static func extractURL(fromLoadedItem item: NSSecureCoding?) -> URL? {
        if let url = item as? URL {
            return MonobrowseDeepLink.isSupportedWebURL(url) ? url : nil
        }
        if let nsURL = item as? NSURL, let url = nsURL as URL? {
            return MonobrowseDeepLink.isSupportedWebURL(url) ? url : nil
        }
        if let text = item as? String {
            return extractFirstWebURL(fromText: text)
        }
        if let data = item as? Data, let text = String(data: data, encoding: .utf8) {
            return extractFirstWebURL(fromText: text)
        }
        return nil
    }

    private nonisolated static func extractFirstWebURL(fromText text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = URL(string: trimmed), MonobrowseDeepLink.isSupportedWebURL(direct) {
            return direct
        }

        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        for match in detector.matches(in: trimmed, options: [], range: range) {
            if let url = match.url, MonobrowseDeepLink.isSupportedWebURL(url) {
                return url
            }
        }
        return nil
    }
}
