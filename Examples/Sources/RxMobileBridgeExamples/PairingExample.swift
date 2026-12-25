import Foundation
import RxMobileBridge
import SwiftUI

/// Example custom payload conforming to `BridgePayload` to reuse the full E2E
/// relay + Bonjour LAN + NAT-PMP WAN transport stack.
public enum ExampleAppPayload: BridgePayload, Equatable {
    case pairRequest(PairRequestPayload)
    case pairAck(PairAckPayload)
    case ping(PingPayload)
    case iceCandidates(ICECandidatesPayload)
    case iceSelected(ICESelectedPayload)

    public var logName: String {
        switch self {
        case .pairRequest: "pair_request"
        case .pairAck: "pair_ack"
        case .ping: "ping"
        case .iceCandidates: "ice_candidates"
        case .iceSelected: "ice_selected"
        }
    }

    public var iceCandidatesPayload: ICECandidatesPayload? {
        if case .iceCandidates(let value) = self { return value }
        return nil
    }

    public var iceSelectedPayload: ICESelectedPayload? {
        if case .iceSelected(let value) = self { return value }
        return nil
    }
}

/// Example showing how to bootstrap an E2E-encrypted multi-path sync client.
public actor PairingClientExample {
    public let identity: DeviceIdentity
    public let client: BridgeSyncClient<ExampleAppPayload>

    public init(relayURL: URL, keychainService: String = "com.example.rxmobilebridge.deviceKey") throws {
        self.identity = try DeviceIdentity.loadOrCreate(service: keychainService)
        self.client = BridgeSyncClient(
            identity: identity,
            relayURL: relayURL,
            directPathsEnabled: true
        )
    }

    public func startListening(
        onInbound: @escaping @Sendable (TransportInbound<ExampleAppPayload>) -> Void,
        onPathChanged: @escaping @Sendable (String, ConnectionPathKind, Int?) -> Void
    ) async {
        await client.start()
        let stream = await client.events()
        Task {
            for await event in stream {
                switch event {
                case .inbound(let inbound):
                    onInbound(inbound)
                case .pathChanged(let peerHex, let path, let rttMillis):
                    onPathChanged(peerHex, path, rttMillis)
                case .stateChanged, .deliveryFailed:
                    break
                }
            }
        }
    }
}

#if os(macOS)
/// Example macOS QR pairing sheet backed by `DesktopPairingSheet`.
@MainActor
public struct DesktopPairingExampleView: View {
    public let identity: DeviceIdentity
    public let servers: [BridgeRelayServer]
    @State private var pendingRequest: PairRequestPayload?

    public init(identity: DeviceIdentity, servers: [BridgeRelayServer]) {
        self.identity = identity
        self.servers = servers
    }

    public var body: some View {
        DesktopPairingSheet(
            servers: servers,
            connectedServerIDs: Set(servers.map(\.id)),
            pendingRequest: pendingRequest,
            appDisplayName: "RxMobileBridge Demo",
            beginPairing: { server in
                PairingToken(
                    relayURL: server.url,
                    desktopPubkeyHex: identity.publicKeyHex,
                    oneTimeSecretHex: PairingToken.makeOneTimeSecret(),
                    expiresAt: Date.now.addingTimeInterval(300),
                    desktopName: Host.current().localizedName ?? "Mac"
                )
            },
            acceptPairing: {
                pendingRequest = nil
            },
            cancelPairing: {
                pendingRequest = nil
            }
        )
    }
}
#endif

#if os(iOS)
/// Example iOS onboarding and paired-computer management flow.
@MainActor
public struct MobilePairingExampleView: View {
    @State private var status: BridgePairingStatus = .idle
    @State private var computers: [PairedComputerRecord] = []
    @State private var activeID: String?
    @State private var showingComputers = false

    public init() {}

    public var body: some View {
        NavigationStack {
            MobilePairingOnboardingView(
                appName: "RxMobileBridge Demo",
                pairingStatus: status,
                onPair: { token, _ in
                    status = .inProgress
                    let record = PairedComputerRecord(
                        pubkeyHex: token.desktopPubkeyHex,
                        displayName: token.desktopName,
                        relayURL: token.relayURL
                    )
                    computers.append(record)
                    activeID = record.id
                    status = .idle
                },
                onCancel: { status = .idle },
                onDismissError: { status = .idle }
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Computers", systemImage: "desktopcomputer") {
                        showingComputers = true
                    }
                }
            }
            .sheet(isPresented: $showingComputers) {
                PairedComputersListView(
                    computers: computers,
                    activeComputerID: activeID,
                    activeRoute: .relay(host: "relay.rxlab.app"),
                    onSwitchActive: { activeID = $0.id },
                    onRename: { target, newName in
                        if let idx = computers.firstIndex(where: { $0.id == target.id }) {
                            computers[idx].displayName = newName
                        }
                    },
                    onRemove: { target in
                        computers.removeAll { $0.id == target.id }
                        if activeID == target.id { activeID = computers.first?.id }
                    }
                )
            }
        }
    }
}
#endif
