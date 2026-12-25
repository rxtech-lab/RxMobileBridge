import Foundation

/// A single reachable address a peer offers for a direct connection.
public struct ICECandidate: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// Discovered via Bonjour; connect by resolving the service name.
        case lanBonjour
        /// A raw local interface IP:port (mDNS-blocked subnets).
        case lanInterface
        /// A mapped public IP:port obtained via NAT-PMP/PCP.
        case wanMapped
    }

    public let kind: Kind
    /// IP literal for `.lanInterface`/`.wanMapped`; unused for `.lanBonjour`.
    public let host: String
    public let port: Int
    /// Bonjour service instance name, set only for `.lanBonjour`.
    public let bonjourName: String?

    public init(kind: Kind, host: String, port: Int, bonjourName: String? = nil) {
        self.kind = kind
        self.host = host
        self.port = port
        self.bonjourName = bonjourName
    }
}

/// The set of candidates one peer offers for a given probing round.
public struct ICECandidatesPayload: Codable, Sendable, Equatable {
    public let sessionID: UUID
    public let candidates: [ICECandidate]
    public let observedPublicIP: String?

    public init(sessionID: UUID, candidates: [ICECandidate], observedPublicIP: String? = nil) {
        self.sessionID = sessionID
        self.candidates = candidates
        self.observedPublicIP = observedPublicIP
    }
}

/// Handshake probe/echo sent over a candidate direct link itself to confirm
/// it is truly usable before promoting it to the active path.
public struct ICESelectedPayload: Codable, Sendable, Equatable {
    public let sessionID: UUID
    /// `false` = probe from the initiator; `true` = echo reply from the peer.
    public let echo: Bool

    public init(sessionID: UUID, echo: Bool) {
        self.sessionID = sessionID
        self.echo = echo
    }
}
