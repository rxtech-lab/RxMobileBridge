import Foundation
import CryptoKit
import Network
import os

/// Services the hub (`BridgeSyncClient`) provides to each per-peer connection manager.
public protocol BridgePeerManagerHost<Payload>: AnyObject, Sendable {
    associatedtype Payload: BridgePayload
    func dial(_ endpoint: NWEndpoint, priority: Int, pathKind: ConnectionPathKind, for manager: BridgePeerConnectionManager<Payload>) async
    func localDirectCandidates() async -> [ICECandidate]
}

/// Per-peer multi-path coordinator. Keeps the relay warm as baseline and races
/// LAN/WAN direct candidates, promoting the first that echoes an `.iceSelected` probe.
public actor BridgePeerConnectionManager<Payload: BridgePayload> {
    public let peerHex: String
    private let peerKey: Curve25519.KeyAgreement.PublicKey
    private let identity: DeviceIdentity
    private let relay: BridgeRelayClient<Payload>
    private weak var host: (any BridgePeerManagerHost<Payload>)?
    private let isDialer: Bool
    private let logger = Logger(subsystem: "app.rxlab.RxMobileBridge", category: "PeerConn")

    private var activePath: ConnectionPathKind = .relay
    private var active: BridgeDirectTransport<Payload>?
    private var lastRTTMillis: Int?
    private var promotedAt: Date?
    public static var staleLinkGracePeriod: TimeInterval { 5 }

    private var probing: [ObjectIdentifier: ProbeInfo] = [:]
    private var probeSessionID = UUID()
    private var knownTargets: [String: DialTarget] = [:]
    private var backoffSeconds = 1
    private var retryTask: Task<Void, Never>?
    private var lastAnsweredOfferSessionID: UUID?

    private var continuations: [UUID: AsyncStream<TransportEvent<Payload>>.Continuation] = [:]

    private struct ProbeInfo {
        let transport: BridgeDirectTransport<Payload>
        let pathKind: ConnectionPathKind
        let initiatedByUs: Bool
        var probeSentAt: Date?
    }

    private struct DialTarget {
        let endpoint: NWEndpoint
        let priority: Int
        let pathKind: ConnectionPathKind
    }

    public init(
        peerHex: String,
        peerKey: Curve25519.KeyAgreement.PublicKey,
        identity: DeviceIdentity,
        relay: BridgeRelayClient<Payload>,
        host: any BridgePeerManagerHost<Payload>
    ) {
        self.peerHex = peerHex
        self.peerKey = peerKey
        self.identity = identity
        self.relay = relay
        self.host = host
        self.isDialer = identity.publicKeyHex < peerHex
    }

    public var currentPath: ConnectionPathKind { activePath }

    public func fallBackToRelay() {
        if active != nil { demote() }
    }

    public func teardown() async {
        probeSessionID = UUID()
        retryTask?.cancel(); retryTask = nil
        let staleProbes = Array(probing.values)
        let staleActive = active
        probing.removeAll()
        active = nil
        activePath = .relay
        knownTargets.removeAll()
        for info in staleProbes { await info.transport.disconnect() }
        await staleActive?.disconnect()
    }

    public func events() -> AsyncStream<TransportEvent<Payload>> {
        AsyncStream { continuation in
            let id = UUID()
            self.continuations[id] = continuation
            continuation.onTermination = { @Sendable [weak self] _ in
                Task { await self?.removeContinuation(id) }
            }
        }
    }

    public func peerUsedRelay(now: Date = Date()) {
        guard hasStaleActiveLink(now: now) else { return }
        logger.warning("[PeerConn] peer=\(String(self.peerHex.prefix(12)), privacy: .public) is using the relay while our direct link is active — dropping stale link")
        demote()
    }

    private func hasStaleActiveLink(now: Date) -> Bool {
        guard active != nil else { return false }
        guard let promotedAt else { return true }
        return now.timeIntervalSince(promotedAt) >= Self.staleLinkGracePeriod
    }

    public func send(_ payload: Payload) async throws {
        if activePath != .relay, let active {
            do {
                try await active.send(payload, to: peerKey)
                return
            } catch {
                logger.error("[PeerConn] direct send failed peer=\(String(self.peerHex.prefix(12)), privacy: .public) — failing over to relay")
                if self.active === active { demote() }
                try Task.checkCancellation()
            }
        }
        try await relay.send(payload, to: peerKey)
    }

    public func offerLocalCandidates() async {
        await offerCandidates()
    }

    public func networkChanged() async {
        retryTask?.cancel(); retryTask = nil
        probeSessionID = UUID()
        knownTargets.removeAll()
        let staleProbes = Array(probing.values)
        probing.removeAll()
        demote()
        backoffSeconds = 1
        for info in staleProbes { await info.transport.disconnect() }
    }

    public func considerBonjourEndpoint(_ endpoint: NWEndpoint) async {
        guard isDialer, active == nil else { return }
        let key = "bonjour:\(endpoint.debugDescription)"
        knownTargets[key] = DialTarget(endpoint: endpoint, priority: 0, pathKind: .directLAN)
        await dialTarget(knownTargets[key]!)
    }

    public func handleRelayICE(_ payload: Payload, now: Date = Date()) async {
        guard let offer = payload.iceCandidatesPayload else { return }
        if hasStaleActiveLink(now: now) {
            logger.warning("[PeerConn] peer=\(String(self.peerHex.prefix(12)), privacy: .public) re-offered candidates while our direct link is active — dropping stale link")
            demote()
        }
        guard active == nil else { return }
        for candidate in offer.candidates {
            let isWAN = candidate.kind == .wanMapped
            guard isWAN || isDialer else { continue }
            guard let endpoint = Self.endpoint(for: candidate) else { continue }
            let key = "\(candidate.kind.rawValue):\(candidate.host):\(candidate.port)"
            let priority = isWAN ? 2 : 1
            let pathKind: ConnectionPathKind = isWAN ? .directWAN : .directLAN
            knownTargets[key] = DialTarget(endpoint: endpoint, priority: priority, pathKind: pathKind)
        }
        dialAllKnownTargets()
        if offer.sessionID != lastAnsweredOfferSessionID {
            lastAnsweredOfferSessionID = offer.sessionID
            await offerCandidates()
        }
    }

    public func registerProbe(_ transport: BridgeDirectTransport<Payload>, pathKind: ConnectionPathKind) {
        guard active == nil else { return }
        probing[ObjectIdentifier(transport)] = ProbeInfo(transport: transport, pathKind: pathKind, initiatedByUs: true, probeSentAt: nil)
    }

    public func beginAdoptIfIdle(_ transport: BridgeDirectTransport<Payload>, now: Date = Date()) -> Bool {
        if hasStaleActiveLink(now: now) {
            logger.warning("[PeerConn] peer=\(String(self.peerHex.prefix(12)), privacy: .public) opened a new direct link — replacing stale active link")
            demote()
        }
        guard active == nil else { return false }
        probing[ObjectIdentifier(transport)] = ProbeInfo(transport: transport, pathKind: .directLAN, initiatedByUs: false, probeSentAt: nil)
        return true
    }

    public func handleDirectEvent(_ event: TransportEvent<Payload>, from transport: BridgeDirectTransport<Payload>) async {
        switch event {
        case .stateChanged(let state):
            await handleDirectState(state, from: transport)
        case .inbound(let inbound):
            await handleDirectInbound(inbound, from: transport)
        case .deliveryFailed, .pathChanged:
            break
        }
    }

    // MARK: - Private

    private func offerCandidates() async {
        guard active == nil, let host else { return }
        let candidates = await host.localDirectCandidates()
        guard active == nil, !candidates.isEmpty else { return }
        let payload = Payload.iceCandidates(ICECandidatesPayload(sessionID: probeSessionID, candidates: candidates))
        try? await relay.send(payload, to: peerKey)
    }

    private func dialAllKnownTargets() {
        guard active == nil else { return }
        let sessionID = probeSessionID
        let targets = knownTargets.values.sorted { $0.priority < $1.priority }
        for target in targets {
            let delay = Double(target.priority) * 0.2
            Task { [weak self] in
                if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                await self?.dialTarget(target, sessionID: sessionID)
            }
        }
    }

    private func dialTarget(_ target: DialTarget, sessionID: UUID? = nil) async {
        guard sessionID == nil || sessionID == probeSessionID else { return }
        guard active == nil, let host else { return }
        guard target.pathKind == .directWAN || isDialer else { return }
        await host.dial(target.endpoint, priority: target.priority, pathKind: target.pathKind, for: self)
    }

    private func handleDirectState(_ state: TransportConnectionState, from transport: BridgeDirectTransport<Payload>) async {
        switch state {
        case .connected:
            if let info = probing[ObjectIdentifier(transport)], info.initiatedByUs {
                probing[ObjectIdentifier(transport)]?.probeSentAt = Date()
                try? await transport.send(Payload.iceSelected(ICESelectedPayload(sessionID: probeSessionID, echo: false)), to: peerKey)
            }
        case .disconnected:
            if transport === active {
                logger.warning("[PeerConn] active direct dropped peer=\(String(self.peerHex.prefix(12)), privacy: .public) — reverting to relay")
                demote()
                dialAllKnownTargets()
            } else if probing[ObjectIdentifier(transport)] != nil {
                probing.removeValue(forKey: ObjectIdentifier(transport))
                scheduleRetryIfIdle()
            }
        case .connecting, .reconnecting:
            break
        }
    }

    private func handleDirectInbound(_ inbound: TransportInbound<Payload>, from transport: BridgeDirectTransport<Payload>) async {
        if let sel = inbound.payload.iceSelectedPayload {
            if sel.echo {
                if let info = probing[ObjectIdentifier(transport)] {
                    let rtt = info.probeSentAt.map { Int(Date().timeIntervalSince($0) * 1000) }
                    promote(transport, pathKind: info.pathKind, rttMillis: rtt)
                }
            } else {
                try? await transport.send(Payload.iceSelected(ICESelectedPayload(sessionID: sel.sessionID, echo: true)), to: peerKey)
                if let info = probing[ObjectIdentifier(transport)] {
                    promote(transport, pathKind: info.pathKind, rttMillis: nil)
                }
            }
            return
        }
        if inbound.payload.iceCandidatesPayload != nil { return }
        if transport === active { emit(.inbound(inbound)) }
    }

    private func promote(_ transport: BridgeDirectTransport<Payload>, pathKind: ConnectionPathKind, rttMillis: Int?) {
        let previousPath = activePath
        active = transport
        activePath = pathKind
        lastRTTMillis = rttMillis
        promotedAt = Date()
        backoffSeconds = 1
        retryTask?.cancel(); retryTask = nil
        let winner = ObjectIdentifier(transport)
        for (oid, info) in probing where oid != winner {
            Task { await info.transport.disconnect() }
        }
        probing.removeAll()
        if let rttMillis {
            logger.info("[PeerConn] promoted \(String(describing: pathKind), privacy: .public) peer=\(String(self.peerHex.prefix(12)), privacy: .public) rtt=\(rttMillis, privacy: .public)ms")
        } else {
            logger.info("[PeerConn] promoted \(String(describing: pathKind), privacy: .public) peer=\(String(self.peerHex.prefix(12)), privacy: .public)")
        }
        guard previousPath != pathKind else { return }
        emit(.pathChanged(peerHex: peerHex, path: pathKind, rttMillis: rttMillis))
    }

    private func demote() {
        let dropped = active
        let previousPath = activePath
        active = nil
        activePath = .relay
        lastRTTMillis = nil
        promotedAt = nil
        if previousPath != .relay {
            logger.info("[PeerConn] demoted \(String(describing: previousPath), privacy: .public) -> relay peer=\(String(self.peerHex.prefix(12)), privacy: .public)")
            emit(.pathChanged(peerHex: peerHex, path: .relay, rttMillis: nil))
        }
        Task { await dropped?.disconnect() }
    }

    private func scheduleRetryIfIdle() {
        guard active == nil, probing.isEmpty, retryTask == nil, !knownTargets.isEmpty else { return }
        let delay = backoffSeconds
        backoffSeconds = min(30, backoffSeconds * 2)
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.retryNow()
        }
    }

    private func retryNow() {
        retryTask = nil
        guard active == nil else { return }
        probeSessionID = UUID()
        dialAllKnownTargets()
    }

    private static func endpoint(for candidate: ICECandidate) -> NWEndpoint? {
        guard candidate.port > 0, candidate.port <= 65535,
              let port = NWEndpoint.Port(rawValue: UInt16(candidate.port)) else { return nil }
        return .hostPort(host: NWEndpoint.Host(candidate.host), port: port)
    }

    private func emit(_ event: TransportEvent<Payload>) {
        for c in continuations.values { c.yield(event) }
    }

    private func removeContinuation(_ id: UUID) { continuations.removeValue(forKey: id) }
}
