import Foundation
import CryptoKit

/// A path over which encrypted `Envelope`s flow between two paired devices.
public protocol BridgeTransport<Payload>: Actor {
    associatedtype Payload: BridgePayload
    func events() -> AsyncStream<TransportEvent<Payload>>
    func connect() async
    func disconnect() async
    func send(_ payload: Payload, to recipient: Curve25519.KeyAgreement.PublicKey) async throws
}

/// The physical path currently carrying data to a peer.
public enum ConnectionPathKind: String, Sendable, Equatable, Codable {
    case relay
    case directLAN
    case directWAN
}

public enum TransportConnectionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case reconnecting(nextAttemptInSeconds: Int)
}

public struct TransportInbound<Payload: BridgePayload>: Sendable {
    public let from: Curve25519.KeyAgreement.PublicKey
    public let fromHex: String
    public let payload: Payload

    public init(from: Curve25519.KeyAgreement.PublicKey, fromHex: String, payload: Payload) {
        self.from = from
        self.fromHex = fromHex
        self.payload = payload
    }
}

public enum TransportEvent<Payload: BridgePayload>: Sendable {
    case stateChanged(TransportConnectionState)
    case inbound(TransportInbound<Payload>)
    case deliveryFailed(toHex: String)
    case pathChanged(peerHex: String, path: ConnectionPathKind, rttMillis: Int?)
}
