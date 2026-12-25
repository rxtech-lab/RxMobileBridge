import Foundation
import CryptoKit
import os

/// Manages a single WebSocket to the relay. Handles E2E encrypt/decrypt, ping
/// keepalive, and exponential-backoff reconnect.
public actor BridgeRelayClient<Payload: BridgePayload>: BridgeTransport {
    public typealias Inbound = TransportInbound<Payload>
    public typealias ConnectionState = TransportConnectionState
    public typealias Event = TransportEvent<Payload>

    private static var maxWebSocketMessageSize: Int { 10 * 1024 * 1024 }
    public static var handshakeTimeoutSeconds: UInt64 { 15 }
    public static var pongTimeoutSeconds: UInt64 { 10 }

    private let identity: DeviceIdentity
    private let relayURL: URL
    private var session: URLSession
    private let logger = Logger(subsystem: "app.rxlab.RxMobileBridge", category: "RelayClient")

    private var task: URLSessionWebSocketTask?
    public private(set) var state: ConnectionState = .disconnected
    private var continuations: [UUID: AsyncStream<Event>.Continuation] = [:]
    private var reconnectAttempt = 0
    private var pingTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var shouldReconnect = true
    private var outstandingPings: Set<UUID> = []

    public init(identity: DeviceIdentity, relayURL: URL) {
        self.identity = identity
        self.relayURL = relayURL
        self.session = Self.makeSession()
    }

    private static func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }

    public func events() -> AsyncStream<Event> {
        AsyncStream { continuation in
            let id = UUID()
            self.continuations[id] = continuation
            continuation.onTermination = { @Sendable [weak self] _ in
                Task { await self?.removeContinuation(id) }
            }
        }
    }

    public func connect() {
        guard task == nil else {
            logger.info("[Relay] connect skipped — socket already assigned relay=\(self.relayURL.absoluteString, privacy: .public) state=\(String(describing: self.state), privacy: .public)")
            return
        }
        shouldReconnect = true
        logger.info("[Relay] connect requested relay=\(self.relayURL.absoluteString, privacy: .public) localKey=\(String(self.identity.publicKeyHex.prefix(12)), privacy: .public)")
        openSocket()
    }

    public func reconnect() {
        shouldReconnect = true
        logger.info("[Relay] reconnect requested relay=\(self.relayURL.absoluteString, privacy: .public) localKey=\(String(self.identity.publicKeyHex.prefix(12)), privacy: .public)")
        closeSocketLocally()
        session.invalidateAndCancel()
        session = Self.makeSession()
        reconnectAttempt = 0
        openSocket()
    }

    public func disconnect() {
        shouldReconnect = false
        logger.info("[Relay] disconnect requested relay=\(self.relayURL.absoluteString, privacy: .public) localKey=\(String(self.identity.publicKeyHex.prefix(12)), privacy: .public)")
        closeSocketLocally()
        emit(.stateChanged(.disconnected))
        state = .disconnected
    }

    public func send(_ payload: Payload, to recipient: Curve25519.KeyAgreement.PublicKey) async throws {
        guard let task else {
            logger.error("[Relay] send failed not connected type=\(payload.logName, privacy: .public) to=\(String(recipient.rawRepresentation.hexString.prefix(12)), privacy: .public) relay=\(self.relayURL.absoluteString, privacy: .public)")
            throw RelayError.notConnected
        }
        let raw = try BridgeEnvelopeCodec<Payload>.encode(payload, from: identity, to: recipient)
        do {
            try await task.send(.data(raw))
        } catch {
            logger.error("[Relay] send failed type=\(payload.logName, privacy: .public) to=\(String(recipient.rawRepresentation.hexString.prefix(12)), privacy: .public) error=\(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    // MARK: - Private

    private func removeContinuation(_ id: UUID) {
        continuations.removeValue(forKey: id)
    }

    private func emit(_ event: Event) {
        for c in continuations.values { c.yield(event) }
    }

    private func updateState(_ newState: ConnectionState) {
        state = newState
        emit(.stateChanged(newState))
    }

    private func openSocket() {
        guard task == nil else { return }
        guard shouldReconnect else { return }

        updateState(.connecting)

        guard var components = URLComponents(url: relayURL, resolvingAgainstBaseURL: false) else {
            handleSocketFailure(of: nil, error: RelayError.invalidURL)
            return
        }
        components.path = Self.webSocketPath(from: components.path)
        components.queryItems = [URLQueryItem(name: "pubkey", value: identity.publicKeyHex)]
        guard let url = components.url else {
            handleSocketFailure(of: nil, error: RelayError.invalidURL)
            return
        }

        logger.info("[Relay] opening websocket url=\(url.absoluteString, privacy: .public)")
        let newTask = session.webSocketTask(with: url)
        newTask.maximumMessageSize = Self.maxWebSocketMessageSize
        task = newTask
        newTask.resume()

        startReceiveLoop()
        sendPing(on: newTask, timeoutSeconds: Self.handshakeTimeoutSeconds)
        startPingLoop()
    }

    private static func webSocketPath(from basePath: String) -> String {
        let trimmed = basePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return "/ws" }
        guard trimmed.split(separator: "/").last != "ws" else { return "/" + trimmed }
        return "/" + trimmed + "/ws"
    }

    private func markConnected(_ socket: URLSessionWebSocketTask) {
        guard socket === task else { return }
        if state != .connected {
            reconnectAttempt = 0
            logger.info("[Relay] connected relay=\(self.relayURL.absoluteString, privacy: .public)")
            updateState(.connected)
        }
    }

    private func startPingLoop() {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25 * 1_000_000_000)
                guard let self else { return }
                await self.pingCurrentSocket()
            }
        }
    }

    public func pingCurrentSocket() {
        guard let task, outstandingPings.isEmpty else { return }
        sendPing(on: task)
    }

    private func sendPing(on socket: URLSessionWebSocketTask, timeoutSeconds: UInt64 = BridgeRelayClient.pongTimeoutSeconds) {
        let pingID = UUID()
        outstandingPings.insert(pingID)
        socket.sendPing { [weak self] error in
            Task { await self?.pingCompleted(pingID, on: socket, error: error) }
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000)
            await self?.pingTimedOut(pingID, on: socket, after: timeoutSeconds)
        }
    }

    private func pingCompleted(_ pingID: UUID, on socket: URLSessionWebSocketTask, error: Error?) {
        guard outstandingPings.remove(pingID) != nil else { return }
        if let error {
            handleSocketFailure(of: socket, error: error)
        } else {
            markConnected(socket)
        }
    }

    private func pingTimedOut(_ pingID: UUID, on socket: URLSessionWebSocketTask, after seconds: UInt64) {
        guard outstandingPings.remove(pingID) != nil, socket === task else { return }
        logger.warning("[Relay] no pong within \(seconds, privacy: .public)s relay=\(self.relayURL.absoluteString, privacy: .public) — treating socket as dead")
        handleSocketFailure(of: socket, error: RelayError.pingTimeout)
    }

    private func startReceiveLoop() {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.receiveOne()
            }
        }
    }

    private func receiveOne() async {
        guard let task else { return }
        do {
            let message = try await task.receive()
            switch message {
            case .data(let data): handleIncoming(data)
            case .string(let s): handleIncoming(Data(s.utf8))
            @unknown default: break
            }
        } catch {
            handleSocketFailure(of: task, error: error)
        }
    }

    private func handleIncoming(_ raw: Data) {
        switch BridgeEnvelopeCodec<Payload>.decode(raw, localIdentity: identity) {
        case .deliveryFailed(let toHex):
            logger.warning("[Relay] delivery failed to=\(String(toHex.prefix(12)), privacy: .public)")
            emit(.deliveryFailed(toHex: toHex))
        case .inbound(let inbound):
            emit(.inbound(inbound))
        case .drop:
            break
        }
    }

    private func handleSocketFailure(of failedTask: URLSessionWebSocketTask?, error: Error) {
        if let failedTask, failedTask !== task { return }

        closeSocketLocally()
        guard shouldReconnect else { return }
        reconnectAttempt += 1
        let maxBackoffExponent = 5
        if reconnectAttempt > maxBackoffExponent { reconnectAttempt = maxBackoffExponent }
        let delay = min(30, Int(pow(2.0, Double(reconnectAttempt))))
        logger.error("[Relay] socket failed relay=\(self.relayURL.absoluteString, privacy: .public) error=\(error.localizedDescription, privacy: .public) reconnectIn=\(delay, privacy: .public)s")
        updateState(.reconnecting(nextAttemptInSeconds: delay))
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
            await self?.openSocket()
        }
    }

    private func closeSocketLocally() {
        pingTask?.cancel(); pingTask = nil
        receiveTask?.cancel(); receiveTask = nil
        outstandingPings.removeAll()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }
}

public enum RelayError: Error, Sendable {
    case notConnected
    case invalidURL
    case pingTimeout
}
