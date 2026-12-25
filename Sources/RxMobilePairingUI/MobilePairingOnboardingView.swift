#if os(iOS)
import PhotosUI
import RxMobilePairing
import SwiftUI
import UIKit

/// Complete iOS pairing screen supporting camera QR scanning and photo-library
/// QR image import, with device naming, haptic feedback, and status overlay.
@MainActor
public struct MobilePairingOnboardingView: View {
    @Environment(\.dismiss) private var dismiss

    public let appName: String
    public let pairingStatus: BridgePairingStatus
    public let showsCancelButton: Bool
    public let onPair: (PairingToken, String) async -> Void
    public let onCancel: () -> Void
    public let onDismissError: () -> Void

    @State private var showScanner = false
    @State private var showScanOptions = false
    @State private var photoPickerShown = false
    @State private var photoItem: PhotosPickerItem?
    @State private var pairingError: String?
    @State private var displayName: String = UIDevice.current.name
    @FocusState private var nameFocused: Bool

    public init(
        appName: String = "RxCode",
        pairingStatus: BridgePairingStatus,
        showsCancelButton: Bool = true,
        onPair: @escaping (PairingToken, String) async -> Void,
        onCancel: @escaping () -> Void = {},
        onDismissError: @escaping () -> Void = {}
    ) {
        self.appName = appName
        self.pairingStatus = pairingStatus
        self.showsCancelButton = showsCancelButton
        self.onPair = onPair
        self.onCancel = onCancel
        self.onDismissError = onDismissError
    }

    private var combinedError: String? {
        if case .failed(let message) = pairingStatus { return message }
        return pairingError
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(.systemBackground), Color.accentColor.opacity(0.06)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 12) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 56))
                            .foregroundStyle(.tint)
                        Text("Pair with your Mac")
                            .font(.title.bold())
                        Text("Open \(appName) on your Mac, go to Settings → Mobile, and scan the pairing QR code.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Device Name")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("Device name", text: $displayName)
                            .textFieldStyle(.roundedBorder)
                            .focused($nameFocused)
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        nameFocused = false
                        showScanOptions = true
                    } label: {
                        Label("Scan QR Code", systemImage: "qrcode.viewfinder")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    if let err = combinedError {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(err)
                                .font(.footnote)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                pairingError = nil
                                onDismissError()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(14)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 36)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .disabled(pairingStatus == .inProgress)
            .blur(radius: pairingStatus == .inProgress ? 6 : 0)

            if pairingStatus == .inProgress {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    VStack(spacing: 16) {
                        ProgressView().controlSize(.large)
                        Text("Pairing with your Mac…").font(.headline)
                        Text("Accept the request on your Mac to continue.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("Cancel") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onCancel()
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(28)
                    .frame(maxWidth: 320)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
            }
        }
        .interactiveDismissDisabled(pairingStatus == .inProgress)
        .confirmationDialog("Add a QR code", isPresented: $showScanOptions, titleVisibility: .visible) {
            Button("Scan with Camera", systemImage: "camera.viewfinder") {
                showScanner = true
            }
            Button("Choose from Photos", systemImage: "photo.on.rectangle") {
                DispatchQueue.main.async { photoPickerShown = true }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showScanner) {
            NavigationStack {
                QRScannerView { value in
                    showScanner = false
                    handleScan(value)
                }
                .ignoresSafeArea()
                .navigationTitle("Scan QR")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close", systemImage: "xmark") { showScanner = false }
                    }
                }
            }
        }
        .photosPicker(isPresented: $photoPickerShown, selection: $photoItem, matching: .images, photoLibrary: .shared())
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await decodePhoto(item) }
        }
        .toolbar {
            if showsCancelButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onCancel()
                        dismiss()
                    }
                }
            }
        }
    }

    private func handleScan(_ value: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        do {
            let token = try PairingToken.parse(value)
            guard !token.isExpired else {
                pairingError = String(localized: "This QR has expired. Generate a new one on your Mac.")
                return
            }
            pairingError = nil
            let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
                await onPair(token, name.isEmpty ? UIDevice.current.name : name)
            }
        } catch {
            pairingError = String(localized: "Unrecognized QR. Try scanning the one from the Mac app.")
        }
    }

    private func decodePhoto(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                pairingError = String(localized: "Couldn't read the selected image.")
                return
            }
            if let value = BridgeQRCode.decode(image: image) {
                handleScan(value)
            } else {
                pairingError = String(localized: "No QR code found in that image.")
            }
        } catch {
            pairingError = String(localized: "Couldn't load the selected image.")
        }
    }
}
#endif
