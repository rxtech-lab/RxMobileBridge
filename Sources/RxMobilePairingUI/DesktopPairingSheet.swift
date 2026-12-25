#if os(macOS)
import AppKit
import RxMobilePairing
import SwiftUI

/// Desktop QR pairing sheet showing the generated pairing token, relay server
/// selector, expiration countdown, and incoming pairing approval prompt.
@MainActor
public struct DesktopPairingSheet: View {
    @Environment(\.dismiss) private var dismiss

    public let servers: [BridgeRelayServer]
    public let connectedServerIDs: Set<UUID>
    public let pendingRequest: PairRequestPayload?
    public let appDisplayName: String
    public let beginPairing: (BridgeRelayServer) -> PairingToken?
    public let acceptPairing: () async -> Void
    public let cancelPairing: () -> Void

    @State private var token: PairingToken?
    @State private var qrImage: NSImage?
    @State private var autoReloadTask: Task<Void, Never>?
    @State private var selectedServerID: UUID?
    @State private var accepting = false

    public init(
        servers: [BridgeRelayServer],
        connectedServerIDs: Set<UUID>,
        pendingRequest: PairRequestPayload?,
        appDisplayName: String = "RxCode",
        beginPairing: @escaping (BridgeRelayServer) -> PairingToken?,
        acceptPairing: @escaping () async -> Void,
        cancelPairing: @escaping () -> Void
    ) {
        self.servers = servers
        self.connectedServerIDs = connectedServerIDs
        self.pendingRequest = pendingRequest
        self.appDisplayName = appDisplayName
        self.beginPairing = beginPairing
        self.acceptPairing = acceptPairing
        self.cancelPairing = cancelPairing
        let firstConnected = servers.first { connectedServerIDs.contains($0.id) }
        self._selectedServerID = State(initialValue: firstConnected?.id ?? servers.first?.id)
    }

    private var connectedServers: [BridgeRelayServer] {
        servers.filter { connectedServerIDs.contains($0.id) }
    }

    private var selectedServer: BridgeRelayServer? {
        servers.first { $0.id == selectedServerID }
    }

    public var body: some View {
        VStack(spacing: 18) {
            Text("Pair a new device")
                .font(.title2)
                .fontWeight(.semibold)

            if let pending = pendingRequest {
                pendingView(pending)
            } else if let image = qrImage {
                qrView(image)
            } else {
                ProgressView()
                    .frame(width: 280, height: 280)
            }

            HStack {
                Button("Cancel", role: .cancel) {
                    cancelPairing()
                    dismiss()
                }
                .disabled(accepting)
                Spacer()
            }
        }
        .frame(width: 400)
        .frame(maxHeight: .infinity)
        .padding(24)
        .overlay {
            if accepting {
                ProgressView("Pairing device…")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .onAppear { startPairing() }
        .onDisappear {
            autoReloadTask?.cancel()
            autoReloadTask = nil
        }
        .onChange(of: selectedServerID) { _, _ in
            startPairing()
        }
    }

    private func startPairing() {
        autoReloadTask?.cancel()
        guard let server = selectedServer,
              let fresh = beginPairing(server)
        else {
            token = nil
            qrImage = nil
            return
        }
        token = fresh
        qrImage = nil
        if let qrString = try? fresh.qrString() {
            qrImage = BridgeQRCode.generateNSImage(from: qrString)
        }
        scheduleAutoReload(for: fresh)
    }

    private func scheduleAutoReload(for token: PairingToken) {
        autoReloadTask = Task { @MainActor in
            let delay = max(0, token.expiresAt.timeIntervalSinceNow)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            guard pendingRequest == nil else { return }
            startPairing()
        }
    }

    @ViewBuilder
    private func qrView(_ image: NSImage) -> some View {
        VStack(spacing: 12) {
            if connectedServers.count > 1 {
                HStack {
                    Text("Relay:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Relay server", selection: $selectedServerID) {
                        ForEach(connectedServers) { server in
                            Text(server.name).tag(Optional(server.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200)
                }
            } else if let server = selectedServer {
                HStack(spacing: 4) {
                    Text("Via:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(server.name)
                        .font(.caption)
                        .fontWeight(.medium)
                }
            }

            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .frame(width: 240, height: 240)
            Text("Scan with the \(appDisplayName) app on your iPhone or iPad.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if let token {
                expirationLabel(for: token)
            }
            Button {
                startPairing()
            } label: {
                Label("Regenerate", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private func expirationLabel(for token: PairingToken) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = Int(token.expiresAt.timeIntervalSince(context.date).rounded(.down))
            if remaining > 0 {
                Label(
                    String(format: "Expires in %d:%02d", remaining / 60, remaining % 60),
                    systemImage: "clock"
                )
                .font(.caption)
                .foregroundStyle(remaining < 30 ? Color.red : Color.secondary)
            } else {
                Text("Expired — generating a new QR code")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func pendingView(_ pending: PairRequestPayload) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "iphone.gen3.badge.play")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("\(pending.displayName) wants to pair")
                .font(.headline)
            Text("Platform: \(pending.platform) • \(pending.appVersion)")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Reject", role: .destructive) {
                    cancelPairing()
                    dismiss()
                }
                .disabled(accepting)
                Button("Accept") {
                    accepting = true
                    Task {
                        await acceptPairing()
                        accepting = false
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(accepting)
            }
        }
    }
}
#endif
