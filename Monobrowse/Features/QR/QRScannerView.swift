@preconcurrency import AVFoundation
import Foundation
import SwiftUI
import UIKit
import VisionKit

/// Strict parser for QR code payloads — accepts ONLY valid `http` and `https` web URLs.
public enum QRPayloadParser {
    public static func extractWebURL(from payload: String) -> URL? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Reject embedded whitespace or control characters inside the payload.
        if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil ||
            trimmed.rangeOfCharacter(from: .controlCharacters) != nil {
            return nil
        }

        guard let components = URLComponents(string: trimmed),
              let rawScheme = components.scheme?.lowercased(),
              rawScheme == "http" || rawScheme == "https",
              let host = components.host,
              !host.isEmpty,
              let url = components.url else {
            return nil
        }

        return url
    }
}

/// Fast monochrome QR scanner sheet using VisionKit `DataScannerViewController` when available,
/// falling back to `AVFoundation` on unsupported hardware, and presenting a clean monochrome
/// URL-paste / Settings card in Simulator or when camera access is denied.
public struct QRScannerView: View {
    private let onURLScanned: (URL) -> Void
    private let onCancel: () -> Void

    @State private var cameraState: CameraAvailabilityState = .checking
    @State private var hasDeliveredURL: Bool = false
    @State private var nonWebPayloadMessage: String?
    @State private var manualURLInput: String = ""
    @State private var manualInputError: String?

    public init(
        onURLScanned: @escaping (URL) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onURLScanned = onURLScanned
        self.onCancel = onCancel
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch cameraState {
            case .checking:
                VStack(spacing: 16) {
                    ProgressView()
                        .tint(.white)
                    Text("Starting camera…")
                        .font(.footnote)
                        .foregroundStyle(QRPalette.midGray)
                }

            case .visionKit:
                VisionKitQRScannerRepresentable(
                    onPayloadScanned: handleScannedPayload
                )
                .saturation(0)
                .ignoresSafeArea()
                .overlay {
                    scannerOverlay
                }

            case .avFoundation:
                AVFoundationQRScannerRepresentable(
                    onPayloadScanned: handleScannedPayload
                )
                .saturation(0)
                .ignoresSafeArea()
                .overlay {
                    scannerOverlay
                }

            case .permissionDenied:
                fallbackCard(
                    title: "Camera Access Needed",
                    subtitle: "Allow camera access in Settings to scan restaurant menus, tickets, and parking QR codes — or paste a web link below.",
                    showOpenSettings: true
                )

            case .unavailable:
                fallbackCard(
                    title: "Camera Unavailable",
                    subtitle: "Live QR scanning requires a physical camera. Paste an http:// or https:// QR link below to open it in Monobrowse.",
                    showOpenSettings: false
                )
            }
        }
        .tint(.white)
        .task {
            await resolveCameraState()
        }
    }

    // MARK: - Monochrome Camera Overlay

    private var scannerOverlay: some View {
        VStack {
            HStack {
                Text("Scan QR Code")
                    .font(.headline.weight(.medium))
                    .foregroundStyle(.white)

                Spacer()

                Button("Close") {
                    onCancel()
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.65))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.white.opacity(0.6), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            Spacer()

            // Thin white monochrome viewfinder frame
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white, lineWidth: 1.5)
                .frame(width: 240, height: 240)
                .accessibilityHidden(true)

            Spacer()

            VStack(spacing: 8) {
                if let message = nonWebPayloadMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.75))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(QRPalette.midGray, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Text("Point at an http:// or https:// QR code")
                        .font(.caption)
                        .foregroundStyle(QRPalette.lightGray)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(.bottom, 32)
        }
    }

    // MARK: - Monochrome Simulator / Permission Fallback Card

    private func fallbackCard(title: String, subtitle: String, showOpenSettings: Bool) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Scan QR Code")
                    .font(.headline.weight(.medium))
                    .foregroundStyle(QRPalette.primaryText)
                Spacer()
                Button("Close") {
                    onCancel()
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(QRPalette.primaryText)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()
                .overlay(QRPalette.border)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(QRPalette.primaryText)
                            .accessibilityHidden(true)

                        Text(title)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(QRPalette.primaryText)

                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(QRPalette.midGray)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if showOpenSettings {
                        Button {
                            if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(settingsURL)
                            }
                        } label: {
                            Text("Open Settings")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(QRPalette.buttonForeground)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(QRPalette.buttonBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Paste QR URL")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(QRPalette.midGray)

                        TextField("https://example.com", text: $manualURLInput)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .submitLabel(.go)
                            .onSubmit {
                                submitManualURL()
                            }
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(QRPalette.primaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 12)
                            .background(QRPalette.background)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(QRPalette.border, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        if let manualInputError {
                            Text(manualInputError)
                                .font(.caption)
                                .foregroundStyle(QRPalette.primaryText)
                        }

                        Button {
                            submitManualURL()
                        } label: {
                            Text("Open Link")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(QRPalette.primaryText)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(QRPalette.surface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(QRPalette.primaryText, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .background(QRPalette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(QRPalette.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(24)
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
            }
        }
        .background(QRPalette.background.ignoresSafeArea())
    }

    // MARK: - Handling & State Resolution

    private func submitManualURL() {
        if let url = QRPayloadParser.extractWebURL(from: manualURLInput) {
            manualInputError = nil
            deliverURLOnce(url)
        } else {
            manualInputError = "Enter a valid http:// or https:// URL."
        }
    }

    private func handleScannedPayload(_ payload: String) {
        guard !hasDeliveredURL else { return }
        if let url = QRPayloadParser.extractWebURL(from: payload) {
            nonWebPayloadMessage = nil
            deliverURLOnce(url)
        } else {
            nonWebPayloadMessage = "Only web links (http:// or https://) are supported."
        }
    }

    private func deliverURLOnce(_ url: URL) {
        guard !hasDeliveredURL else { return }
        hasDeliveredURL = true
        onURLScanned(url)
    }

    private func resolveCameraState() async {
        #if targetEnvironment(simulator)
        cameraState = .unavailable
        return
        #else
        guard AVCaptureDevice.default(for: .video) != nil else {
            cameraState = .unavailable
            return
        }

        let status = AVCaptureDevice.authorizationStatus(for: .video)
        let isAuthorized: Bool
        switch status {
        case .authorized:
            isAuthorized = true
        case .notDetermined:
            isAuthorized = await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            isAuthorized = false
        @unknown default:
            isAuthorized = false
        }

        guard isAuthorized else {
            cameraState = .permissionDenied
            return
        }

        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
            cameraState = .visionKit
        } else {
            cameraState = .avFoundation
        }
        #endif
    }
}

private enum CameraAvailabilityState: Equatable {
    case checking
    case visionKit
    case avFoundation
    case permissionDenied
    case unavailable
}

// MARK: - VisionKit DataScannerViewController Wrapper

private struct VisionKitQRScannerRepresentable: UIViewControllerRepresentable {
    let onPayloadScanned: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPayloadScanned: onPayloadScanned)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .fast,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: false,
            isGuidanceEnabled: false,
            isHighlightingEnabled: false
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ uiViewController: DataScannerViewController, context: Context) {
        context.coordinator.onPayloadScanned = onPayloadScanned
    }

    static func dismantleUIViewController(_ uiViewController: DataScannerViewController, coordinator: Coordinator) {
        uiViewController.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onPayloadScanned: (String) -> Void
        private var hasDeliveredValidURL = false

        init(onPayloadScanned: @escaping (String) -> Void) {
            self.onPayloadScanned = onPayloadScanned
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            process(items: addedItems, in: dataScanner)
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didUpdate updatedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            process(items: updatedItems, in: dataScanner)
        }

        private func process(items: [RecognizedItem], in scanner: DataScannerViewController) {
            guard !hasDeliveredValidURL else { return }
            for item in items {
                guard case .barcode(let barcode) = item,
                      let payload = barcode.payloadStringValue else {
                    continue
                }
                if QRPayloadParser.extractWebURL(from: payload) != nil {
                    hasDeliveredValidURL = true
                    scanner.stopScanning()
                    onPayloadScanned(payload)
                    return
                } else {
                    onPayloadScanned(payload)
                }
            }
        }
    }
}

// MARK: - AVFoundation Fallback Scanner

private struct AVFoundationQRScannerRepresentable: UIViewControllerRepresentable {
    let onPayloadScanned: (String) -> Void

    func makeUIViewController(context: Context) -> AVQRScannerViewController {
        let controller = AVQRScannerViewController()
        controller.onPayloadScanned = onPayloadScanned
        return controller
    }

    func updateUIViewController(_ uiViewController: AVQRScannerViewController, context: Context) {
        uiViewController.onPayloadScanned = onPayloadScanned
    }
}

@MainActor
private final class AVQRScannerViewController: UIViewController {
    var onPayloadScanned: ((String) -> Void)?

    private let sessionBox = CaptureSessionBox()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var hasDeliveredValidURL = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureCaptureSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionBox.startRunning()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionBox.stopRunning()
    }

    private func configureCaptureSession() {
        let session = sessionBox.session
        session.beginConfiguration()

        guard let videoDevice = AVCaptureDevice.default(for: .video),
              let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
              session.canAddInput(videoInput) else {
            session.commitConfiguration()
            return
        }
        session.addInput(videoInput)

        let metadataOutput = AVCaptureMetadataOutput()
        guard session.canAddOutput(metadataOutput) else {
            session.commitConfiguration()
            return
        }
        session.addOutput(metadataOutput)

        metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
        if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
            metadataOutput.metadataObjectTypes = [.qr]
        }

        session.commitConfiguration()

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.addSublayer(preview)
        self.previewLayer = preview
    }

    private func handleDetectedPayload(_ payload: String) {
        guard !hasDeliveredValidURL else { return }
        if QRPayloadParser.extractWebURL(from: payload) != nil {
            hasDeliveredValidURL = true
            sessionBox.stopRunning()
            onPayloadScanned?(payload)
        } else {
            onPayloadScanned?(payload)
        }
    }
}

extension AVQRScannerViewController: AVCaptureMetadataOutputObjectsDelegate {
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let payloads = metadataObjects.compactMap { object -> String? in
            guard let readable = object as? AVMetadataMachineReadableCodeObject,
                  readable.type == .qr else {
                return nil
            }
            return readable.stringValue
        }

        guard let firstPayload = payloads.first else { return }
        Task { @MainActor [weak self] in
            self?.handleDetectedPayload(firstPayload)
        }
    }
}

/// Serializes `AVCaptureSession` start/stop calls off the main thread in a Swift 6-safe wrapper.
private final class CaptureSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.monobrowse.qr.session", qos: .userInitiated)

    func startRunning() {
        queue.async { [session] in
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    func stopRunning() {
        queue.async { [session] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }
}

// MARK: - Strict Monochrome Palette (PRD Hex Values Only)

private enum QRPalette {
    static let black = UIColor(red: 0, green: 0, blue: 0, alpha: 1)
    static let darkGray = UIColor(red: 28 / 255, green: 28 / 255, blue: 30 / 255, alpha: 1)
    static let midGrayUI = UIColor(red: 142 / 255, green: 142 / 255, blue: 147 / 255, alpha: 1)
    static let lightGrayUI = UIColor(red: 242 / 255, green: 242 / 255, blue: 247 / 255, alpha: 1)
    static let white = UIColor(red: 1, green: 1, blue: 1, alpha: 1)

    static let midGray = Color(midGrayUI)
    static let lightGray = Color(lightGrayUI)

    static let background = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? black : white
    })

    static let surface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? darkGray : lightGrayUI
    })

    static let primaryText = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? white : black
    })

    static let border = Color(midGrayUI.withAlphaComponent(0.35))

    static let buttonBackground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? white : black
    })

    static let buttonForeground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? black : white
    })
}
