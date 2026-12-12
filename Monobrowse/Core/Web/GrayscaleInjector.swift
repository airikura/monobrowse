import Foundation
import WebKit

/// Injects pure CSS grayscale styling into every web document (main frame and subframes)
/// at document start, and maintains it with a lightweight `MutationObserver` against SPA
/// head/style rewrites. Intentionally avoids color inversion or contrast crushing so PDFs,
/// restaurant menus, and QR tickets remain crisp and legible.
public enum GrayscaleInjector: Sendable {
    public static let styleElementID = "monobrowse-grayscale-style"

    public static let cssRule =
        "html { filter: grayscale(100%) !important; -webkit-filter: grayscale(100%) !important; }"

    /// JavaScript payload injected at `.atDocumentStart` across all frames.
    public static let scriptSource: String = """
    (function() {
        "use strict";
        var STYLE_ID = "\(styleElementID)";
        var CSS_RULE = "\(cssRule)";

        function ensureGrayscaleStyle() {
            try {
                var existing = document.getElementById(STYLE_ID);
                if (existing) {
                    if (existing.textContent !== CSS_RULE) {
                        existing.textContent = CSS_RULE;
                    }
                    if (!existing.isConnected) {
                        var parent = document.head || document.documentElement;
                        if (parent) {
                            parent.appendChild(existing);
                        }
                    }
                    return;
                }

                var target = document.head || document.documentElement;
                if (!target) {
                    return;
                }

                var style = document.createElement("style");
                style.id = STYLE_ID;
                style.type = "text/css";
                style.textContent = CSS_RULE;
                target.appendChild(style);
            } catch (_) {
                // Ignore non-HTML documents (e.g. raw PDF/XML views) safely.
            }
        }

        function startObserver() {
            try {
                if (typeof MutationObserver === "undefined") {
                    return;
                }
                var root = document.documentElement || document;
                if (!root) {
                    return;
                }
                var observer = new MutationObserver(function() {
                    var existing = document.getElementById(STYLE_ID);
                    if (!existing || !existing.isConnected || existing.textContent !== CSS_RULE) {
                        ensureGrayscaleStyle();
                    }
                });
                observer.observe(root, { childList: true, subtree: true });
            } catch (_) {
                // Ignore observer errors on restricted documents.
            }
        }

        ensureGrayscaleStyle();
        startObserver();

        if (document.readyState === "loading") {
            document.addEventListener("DOMContentLoaded", function() {
                ensureGrayscaleStyle();
            }, { once: true });
        }
    })();
    """

    /// Creates the `WKUserScript` configured for `.atDocumentStart` on both main frames and subframes.
    @MainActor
    public static func makeUserScript() -> WKUserScript {
        WKUserScript(
            source: scriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
    }
}
