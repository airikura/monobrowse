import SwiftUI
import UIKit
import WebKit

/// SwiftUI bridge hosting `WebSessionController`'s current ephemeral `WKWebView`.
/// Automatically swaps the embedded `WKWebView` whenever `controller.webViewRevision` changes
/// (after session teardown/wipe), while disabling pull-to-refresh and preserving PDF pinch-to-zoom.
public struct MonochromeWebView: UIViewRepresentable {
    public let controller: WebSessionController

    public init(controller: WebSessionController) {
        self.controller = controller
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: .zero)
        container.backgroundColor = .clear
        attachCurrentWebView(to: container, coordinator: context.coordinator)
        return container
    }

    public func updateUIView(_ uiView: UIView, context: Context) {
        let revision = controller.webViewRevision
        let activeWebView = controller.webView

        if context.coordinator.attachedRevision != revision
            || context.coordinator.attachedWebView !== activeWebView {
            attachCurrentWebView(to: uiView, coordinator: context.coordinator)
        }

        // Re-assert no pull-to-refresh while preserving native pinch-to-zoom for PDFs.
        if activeWebView.scrollView.refreshControl != nil {
            activeWebView.scrollView.refreshControl = nil
        }
        activeWebView.scrollView.bouncesZoom = true
        activeWebView.scrollView.pinchGestureRecognizer?.isEnabled = true
    }

    private func attachCurrentWebView(to container: UIView, coordinator: Coordinator) {
        for subview in container.subviews {
            subview.removeFromSuperview()
        }

        let webView = controller.webView
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.scrollView.refreshControl = nil
        webView.scrollView.bounces = true
        webView.scrollView.bouncesZoom = true
        webView.scrollView.pinchGestureRecognizer?.isEnabled = true

        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        coordinator.attachedRevision = controller.webViewRevision
        coordinator.attachedWebView = webView
    }

    @MainActor
    public final class Coordinator {
        var attachedRevision: Int = -1
        weak var attachedWebView: WKWebView?
    }
}
