import Foundation

/// A relay server selectable when generating a pairing QR code or connecting.
public struct BridgeRelayServer: Codable, Identifiable, Sendable, Hashable {
    public var id: UUID
    public var name: String
    public var url: String
    public var isEnabled: Bool

    public init(id: UUID = UUID(), name: String, url: String, isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.url = url
        self.isEnabled = isEnabled
    }

    public var displayHost: String? {
        URL(string: url)?.host
    }
}

/// Summary of a paired desktop computer shown in mobile UI.
public struct PairedComputerRecord: Codable, Identifiable, Sendable, Hashable {
    public var pubkeyHex: String
    public var displayName: String
    public var pairedAt: Date
    public var lastSeen: Date?
    public var relayURL: String?

    public var id: String { pubkeyHex }

    public var relayDisplayName: String? {
        guard let urlString = relayURL,
              let url = URL(string: urlString),
              let host = url.host else { return nil }
        return host
    }

    public init(
        pubkeyHex: String,
        displayName: String,
        pairedAt: Date = .now,
        lastSeen: Date? = nil,
        relayURL: String? = nil
    ) {
        self.pubkeyHex = pubkeyHex
        self.displayName = displayName
        self.pairedAt = pairedAt
        self.lastSeen = lastSeen
        self.relayURL = relayURL
    }
}

/// Status of an active mobile pairing flow.
public enum BridgePairingStatus: Equatable, Sendable {
    case idle
    case inProgress
    case failed(String)
}
