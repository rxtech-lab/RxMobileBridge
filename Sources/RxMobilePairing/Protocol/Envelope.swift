import Foundation

/// Cleartext relay envelope. Everything inside `ct` is opaque to the relay.
public struct Envelope: Codable, Sendable, Equatable {
    public let v: Int
    public let to: String
    public let from: String
    public let nonce: String
    public let ct: String

    public init(v: Int = 1, to: String, from: String, nonce: Data, ct: Data) {
        self.v = v
        self.to = to
        self.from = from
        self.nonce = nonce.base64EncodedString()
        self.ct = ct.base64EncodedString()
    }

    public var nonceData: Data? { Data(base64Encoded: nonce) }
    public var ciphertextData: Data? { Data(base64Encoded: ct) }
}

/// Sent by the relay back to a sender when the recipient is offline.
public struct DeliveryFailedNotice: Codable, Sendable, Equatable {
    public let v: Int
    public let type: String
    public let to: String

    public init(v: Int = 1, type: String = "delivery_failed", to: String) {
        self.v = v
        self.type = type
        self.to = to
    }
}
