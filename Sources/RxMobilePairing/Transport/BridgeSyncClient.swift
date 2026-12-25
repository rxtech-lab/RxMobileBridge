import Foundation
import CryptoKit
import Network
import os

/// High-level multi-path sync facade used by both desktop and mobile apps.
///
/// Owns the always-warm `BridgeRelayClient` plus, when `directPathsEnabled`, a
/// `BridgePeerConnectionManager` per paired peer, Bonjour advertiser/browser,
/// `NWPathMonitor`, and NAT-PMP `PortMapper`.
public actor BridgeSyncClient<Payload: BridgePayload>: BridgePeerManagerHost {
    public let identity: DeviceIdentity
    public nonisolated let relayURL: URL
    public let directPathsEnabled: Bool
    private let bonjourServiceType: String
    private let relay: BridgeRelayClient<Payload>
    private let logger = Logger(subsystem: "app.rxlab.RxMobileBridge", category: "SyncClient")

    private var peers: [String: Curve25519.KeyAgreement.PublicKey] = [:]
    private var managers: [String: BridgePeerConnectionManager<Payload>] = [:]
    private var advertiser: BonjourAdvertiser?
    private var browser: BonjourBrowser?
    private var pathMonitor: NWPathMonitor?
    private var hasReceivedNetworkPath = false
    private var lastNetworkPathSignature: String?
    private let portMapper = PortMapper()
    private var currentWANMapping: PortMapping?
    private var wanRenewTask: Task<Void, Never>?
    private var hubStarted = false
    private var pumpTasks: [UUID: Task<Void, Never>] = [:]
    private var continuations: [UUID: AsyncStream<TransportEvent<Payload>>.Continuation] = [:]

    public init(
        identity: DeviceIdentity,
        relayURL: URL,
        directPathsEnabled: Bool = false,
        bonjourServiceType: String = rxcodeSyncBonjourType
    ) {
        self.identity = identity
        self.relayURL = relayURL
        self.directPathsEnabled = directPathsEnabled
        self.bonjourServiceType = bonjourServiceType
        self.relay = BridgeRelayClient(identity: identity, relayURL: relayURL)
    }

    public func start() async {
        startPathMonitorIfNeeded()
        if directPathsEnabled { await startHubIfNeeded() }
        await relay.reconnect()
        guard directPathsEnabled else { return }
        for (hex, key) in peers { startManager(forHex: hex, key: key) }
    }

    public func stop() async {
        pathMonitor?.cancel(); pathMonitor = nil
        await relay.disconnect()
        for task in pumpTasks.values { task.cancel() }
        pumpTasks.removeAll()
        wanRenewTask?.cancel(); wanRenewTask = nil
        hasReceivedNetworkPath = false
        lastNetworkPathSignature = nil
        await advertiser?.stop()
        await browser?.stop()
        let directPeers = await withTaskGroup(of: String?.self) { group in
            for manager in managers.values {
                group.addTask { await manager.currentPath == .relay ? nil : manager.peerHex }
            }
            var hexes: [String] = []
            for await hex in group { if let hex { hexes.append(hex) } }
            return hexes
        }
        let stopping = Array(managers.values)
        managers.removeAll()
        for manager in stopping { await manager.teardown() }
        for hex in directPeers {
            emitUp(.pathChanged(peerHex: hex, path: .relay, rttMillis: nil))
        }
        hubStarted = false
    }

    public func events() async -> AsyncStream<TransportEvent<Payload>> {
        guard directPathsEnabled else { return await relay.events() }
        return AsyncStream { continuation in
            let id = UUID()
            self.continuations[id] = continuation
            continuation.onTermination = { @Sendable [weak self] _ in
                Task { await self?.removeContinuation(id) }
            }
        }
    }

    public func addPeer(_ pubkeyHex: String) throws {
        guard let raw = Data(hexString: pubkeyHex) else { throw SyncError.invalidPubkey }
        let key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw)
        peers[pubkeyHex] = key
        startManager(forHex: pubkeyHex, key: key)
    }

    private func startManager(forHex pubkeyHex: String, key: Curve25519.KeyAgreement.PublicKey) {
        guard directPathsEnabled, managers[pubkeyHex] == nil else { return }
        let manager = BridgePeerConnectionManager(peerHex: pubkeyHex, peerKey: key, identity: identity, relay: relay, host: self)
        managers[pubkeyHex] = manager
        track { [weak self] in
            let stream = await manager.events()
            for await event in stream { await self?.forward(event, from: manager) }
        }
        track { [weak self, weak manager] in
            guard let self, let manager else { return }
            if await self.relayIsConnected { await manager.offerLocalCandidates() }
        }
    }

    private func forward(_ event: TransportEvent<Payload>, from manager: BridgePeerConnectionManager<Payload>) {
        guard managers[manager.peerHex] === manager else { return }
        emitUp(event)
    }

    private var relayIsConnected: Bool {
        get async { await relay.state == .connected }
    }

    public func removePeer(_ pubkeyHex: String) async {
        peers.removeValue(forKey: pubkeyHex)
        if let manager = managers.removeValue(forKey: pubkeyHex) {
            await manager.teardown()
        }
    }

    public func peer(forHex hex: String) -> Curve25519.KeyAgreement.PublicKey? { peers[hex] }

    public func fallBackToRelay(forPeer hex: String) async {
        guard peers[hex] != nil, await relayIsConnected, !Task.isCancelled else { return }
        await relay.pingCurrentSocket()
        await managers[hex]?.fallBackToRelay()
    }

    public func send(_ payload: Payload, toHex hex: String) async throws {
        guard let key = peers[hex] else { throw SyncError.unknownPeer }
        if directPathsEnabled, let manager = managers[hex] {
            try await manager.send(payload)
        } else {
            try await relay.send(payload, to: key)
        }
    }

    public func broadcast(_ payload: Payload) async {
        for (hex, key) in peers {
            if directPathsEnabled, let manager = managers[hex] {
                try? await manager.send(payload)
            } else {
                try? await relay.send(payload, to: key)
            }
        }
    }

    // MARK: - BridgePeerManagerHost

    public func dial(_ endpoint: NWEndpoint, priority: Int, pathKind: ConnectionPathKind, for manager: BridgePeerConnectionManager<Payload>) async {
        guard let key = peers[manager.peerHex] else { return }
        let transport = BridgeDirectTransport<Payload>(outboundTo: endpoint, identity: identity, expectedPeer: key)
        await manager.registerProbe(transport, pathKind: pathKind)
        track { [weak manager] in
            let stream = await transport.events()
            for await event in stream { await manager?.handleDirectEvent(event, from: transport) }
        }
        await transport.connect()
    }

    public func localDirectCandidates() async -> [ICECandidate] {
        guard let port = await advertiser?.listeningPort() else { return [] }
        var candidates: [ICECandidate] = []
        for ip in NetworkInterfaces.localIPAddresses() {
            candidates.append(ICECandidate(kind: .lanInterface, host: ip, port: Int(port)))
        }
        if let wan = currentWANMapping {
            candidates.append(ICECandidate(kind: .wanMapped, host: wan.publicIP, port: Int(wan.externalPort)))
        }
        return candidates
    }

    // MARK: - Hub plumbing

    private func startHubIfNeeded() async {
        guard !hubStarted else { return }
        hubStarted = true

        let relayEvents = await relay.events()
        track { [weak self] in
            for await event in relayEvents { await self?.handleRelayEvent(event) }
        }

        let advertiser = BonjourAdvertiser(localPubkeyHex: identity.publicKeyHex, serviceType: bonjourServiceType)
        self.advertiser = advertiser
        track { [weak self] in
            let accepted = await advertiser.acceptedConnections()
            await advertiser.start()
            for await connection in accepted { await self?.adoptInbound(connection) }
        }
        track { [weak self] in
            let ready = await advertiser.portReady()
            for await _ in ready { await self?.handleListenerReady() }
        }

        let browser = BonjourBrowser(serviceType: bonjourServiceType)
        self.browser = browser
        track { [weak self] in
            let discoveries = await browser.discoveries()
            await browser.start()
            for await peer in discoveries { await self?.handleDiscovery(peer) }
        }
    }

    private func startPathMonitorIfNeeded() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            guard let monitor else { return }
            let signature = Self.networkPathSignature(path)
            Task { await self?.handlePathChange(from: monitor, signature: signature) }
        }
        monitor.start(queue: DispatchQueue(label: "app.rxlab.RxMobileBridge.pathmonitor"))
    }

    private func handleListenerReady() async {
        await refreshWANMapping()
        for manager in managers.values {
            await manager.offerLocalCandidates()
        }
    }

    private func handleRelayEvent(_ event: TransportEvent<Payload>) async {
        switch event {
        case .inbound(let inbound) where inbound.payload.isICESignaling:
            await managers[inbound.fromHex]?.handleRelayICE(inbound.payload)
            return
        case .inbound(let inbound):
            await managers[inbound.fromHex]?.peerUsedRelay()
        case .stateChanged(.connected):
            for manager in managers.values {
                Task { await manager.offerLocalCandidates() }
            }
        default:
            break
        }
        emitUp(event)
    }

    public nonisolated static func networkPathSignature(_ path: NWPath) -> String {
        let interfaces = path.availableInterfaces
            .filter { $0.type == .wifi || $0.type == .cellular || $0.type == .wiredEthernet }
            .map { "\($0.name):\($0.type)" }
            .sorted()
            .joined(separator: ",")
        return "\(path.status)|\(interfaces)"
    }

    private func handlePathChange(from monitor: NWPathMonitor, signature: String) async {
        guard pathMonitor === monitor else { return }
        guard hasReceivedNetworkPath else {
            hasReceivedNetworkPath = true
            lastNetworkPathSignature = signature
            logger.info("[SyncClient] initial network path=\(signature, privacy: .public)")
            return
        }
        guard signature != lastNetworkPathSignature else { return }
        logger.info("[SyncClient] network path changed from=\(self.lastNetworkPathSignature ?? "<nil>", privacy: .public) to=\(signature, privacy: .public)")
        lastNetworkPathSignature = signature
        await refreshConnections(monitor: monitor)
    }

    public func recoverAfterWake() async {
        guard let monitor = pathMonitor else { return }
        await refreshConnections(monitor: monitor)
    }

    private func refreshConnections(monitor: NWPathMonitor) async {
        currentWANMapping = nil
        for manager in managers.values {
            await manager.networkChanged()
        }
        await browser?.restart()
        guard pathMonitor === monitor else { return }
        await relay.reconnect()
        await refreshWANMapping()
        for manager in managers.values { await manager.offerLocalCandidates() }
    }

    private func refreshWANMapping() async {
        guard !Task.isCancelled else { return }
        guard let port = await advertiser?.listeningPort() else { return }
        guard !Task.isCancelled else { return }
        let mapping = await portMapper.requestMapping(internalPort: port)
        guard !Task.isCancelled else { return }
        currentWANMapping = mapping
        wanRenewTask?.cancel()
        guard let mapping, mapping.lifetimeSeconds > 0 else { return }
        let renewAfter = max(60, Int(mapping.lifetimeSeconds) / 2)
        wanRenewTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(renewAfter) * 1_000_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.refreshWANMapping()
        }
    }

    private func handleDiscovery(_ peer: DiscoveredDirectPeer) async {
        guard let manager = managers[peer.pubkeyHex] else { return }
        await manager.considerBonjourEndpoint(peer.endpoint)
    }

    private func adoptInbound(_ connection: NWConnection) async {
        let transport = BridgeDirectTransport<Payload>(adopting: connection, identity: identity)
        track { [weak self] in
            let stream = await transport.events()
            var bound: BridgePeerConnectionManager<Payload>?
            for await event in stream {
                if bound == nil, case .inbound(let inbound) = event {
                    guard let manager = await self?.manager(forHex: inbound.fromHex),
                          await manager.beginAdoptIfIdle(transport) else {
                        await transport.disconnect()
                        return
                    }
                    bound = manager
                }
                if let manager = bound {
                    await manager.handleDirectEvent(event, from: transport)
                }
            }
        }
        await transport.connect()
    }

    private func manager(forHex hex: String) -> BridgePeerConnectionManager<Payload>? { managers[hex] }

    private func track(_ body: @escaping @Sendable () async -> Void) {
        let id = UUID()
        let task = Task { [weak self] in
            await body()
            await self?.untrack(id)
        }
        pumpTasks[id] = task
    }

    private func untrack(_ id: UUID) { pumpTasks.removeValue(forKey: id) }

    private func emitUp(_ event: TransportEvent<Payload>) {
        for c in continuations.values { c.yield(event) }
    }

    private func removeContinuation(_ id: UUID) { continuations.removeValue(forKey: id) }
}

public enum SyncError: Error, Sendable {
    case unknownPeer
    case invalidPubkey
}
