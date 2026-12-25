import Foundation
import CryptoKit
import Security

/// QR-code payload the desktop generates and the mobile scans.
///
/// Encoded as base64-JSON (URL-safe). Carries everything mobile needs to find
/// the relay, encrypt the first envelope, and prove freshness — but contains
/// no long-term mobile secret.
public struct PairingToken: Codable, Sendable, Equatable {
    public let v: Int
    public let relayURL: String
    public let desktopPubkeyHex: String
    public let sessionID: UUID
    public let oneTimeSecretHex: String
    public let issuedAt: Date
    public let expiresAt: Date
    public let desktopName: String

    public init(
        v: Int = 1,
        relayURL: String,
        desktopPubkeyHex: String,
        sessionID: UUID = UUID(),
        oneTimeSecretHex: String,
        issuedAt: Date = .now,
        expiresAt: Date,
        desktopName: String
    ) {
        self.v = v
        self.relayURL = relayURL
        self.desktopPubkeyHex = desktopPubkeyHex
        self.sessionID = sessionID
        self.oneTimeSecretHex = oneTimeSecretHex
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.desktopName = desktopName
    }

    /// True if `Date.now` is past `expiresAt`.
    public var isExpired: Bool { Date.now > expiresAt }

    public var oneTimeSecret: Data? { Data(hexString: oneTimeSecretHex) }

    public var desktopPublicKey: Curve25519.KeyAgreement.PublicKey? {
        guard let raw = Data(hexString: desktopPubkeyHex) else { return nil }
        return try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw)
    }

    // MARK: - QR encoding

    public static let deeplinkHost = "code.rxlab.app"
    public static let deeplinkPath = "/pair"
    public static let legacySchemePrefix = "rxcode-pair:"

    public func qrString(
        host: String = PairingToken.deeplinkHost,
        path: String = PairingToken.deeplinkPath
    ) throws -> String {
        try deeplinkString(host: host, path: path)
    }

    public func deeplinkString(
        host: String = PairingToken.deeplinkHost,
        path: String = PairingToken.deeplinkPath
    ) throws -> String {
        let token = try encodedToken()
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        components.queryItems = [
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "relay", value: relayURL),
        ]
        guard let url = components.url else { throw PairingError.malformed }
        return url.absoluteString
    }

    public func legacyQRString(prefix: String = PairingToken.legacySchemePrefix) throws -> String {
        prefix + (try encodedToken())
    }

    private func encodedToken() throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        return data.base64EncodedString(options: .init())
    }

    public static func parse(
        _ qrString: String,
        deeplinkHost: String = PairingToken.deeplinkHost,
        deeplinkPath: String = PairingToken.deeplinkPath,
        legacySchemePrefix: String = PairingToken.legacySchemePrefix
    ) throws -> PairingToken {
        let b64: String
        if qrString.hasPrefix(legacySchemePrefix) {
            b64 = String(qrString.dropFirst(legacySchemePrefix.count))
        } else if let token = deeplinkToken(from: qrString, host: deeplinkHost, path: deeplinkPath) {
            b64 = token
        } else {
            throw PairingError.malformed
        }
        guard let data = Data(base64Encoded: b64) else { throw PairingError.malformed }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PairingToken.self, from: data)
    }

    private static func deeplinkToken(from qrString: String, host: String, path: String) -> String? {
        guard let url = URL(string: qrString),
              url.scheme == "https",
              url.host?.lowercased() == host.lowercased(),
              url.path == path,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        return components.queryItems?.first(where: { $0.name == "token" })?.value
    }

    public static func makeOneTimeSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess)
        return Data(bytes).hexString
    }
}

public enum PairingError: Error, Sendable, Equatable {
    case malformed
    case expired
}
