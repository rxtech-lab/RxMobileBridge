#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit
import os

private let scannerLogger = Logger(subsystem: "app.rxlab.RxMobileBridge", category: "QRScanner")

/// Presents the rear camera and reports the first detected QR string.
public struct QRScannerView: UIViewControllerRepresentable {
    public let onResult: (String) -> Void

    public init(onResult: @escaping (String) -> Void) {
        self.onResult = onResult
    }

    public func makeUIViewController(context: Context) -> ScannerVC {
        scannerLogger.info("makeUIViewController")
        let vc = ScannerVC()
        vc.onResult = onResult
        return vc
    }

    public func updateUIViewController(_ uiViewController: ScannerVC, context: Context) {}

    public final class ScannerVC: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        public var onResult: ((String) -> Void)?
        private let session = AVCaptureSession()
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
        private var rotationObservation: NSKeyValueObservation?

        public override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .systemBackground

            let authStatus = AVCaptureDevice.authorizationStatus(for: .video)
            scannerLogger.info("viewDidLoad authStatus=\(authStatus.rawValue, privacy: .public)")

            switch authStatus {
            case .authorized:
                configureSession()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    scannerLogger.info("camera access granted=\(granted, privacy: .public)")
                    DispatchQueue.main.async {
                        if granted { self?.configureSession() }
                    }
                }
            case .denied, .restricted:
                scannerLogger.error("camera access denied/restricted")
            @unknown default:
                scannerLogger.error("camera access unknown status")
            }
        }

        private func configureSession() {
            guard let device = AVCaptureDevice.default(for: .video) else {
                scannerLogger.error("no default video device")
                return
            }
            let input: AVCaptureDeviceInput
            do {
                input = try AVCaptureDeviceInput(device: device)
            } catch {
                scannerLogger.error("device input error: \(error.localizedDescription, privacy: .public)")
                return
            }
            guard session.canAddInput(input) else {
                scannerLogger.error("cannot add camera input")
                return
            }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                output.metadataObjectTypes = [.qr]
            }
            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = view.layer.bounds
            view.layer.addSublayer(preview)
            previewLayer = preview

            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
            rotationCoordinator = coordinator
            applyPreviewRotation()
            rotationObservation = coordinator.observe(
                \.videoRotationAngleForHorizonLevelPreview,
                options: [.new]
            ) { [weak self] _, _ in
                DispatchQueue.main.async { self?.applyPreviewRotation() }
            }

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.startRunning()
            }
        }

        private func applyPreviewRotation() {
            guard let coordinator = rotationCoordinator,
                  let connection = previewLayer?.connection else { return }
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        }

        public override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.layer.bounds
        }

        public override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if session.isRunning {
                session.stopRunning()
            }
        }

        public nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = obj.stringValue else { return }
            MainActor.assumeIsolated {
                session.stopRunning()
                onResult?(value)
            }
        }
    }
}
#endif
