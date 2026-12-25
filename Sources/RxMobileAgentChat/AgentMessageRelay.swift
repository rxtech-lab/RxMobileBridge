import CryptoKit
import Foundation
import RxMobilePairing

public struct EncryptedAgentRelayEntry<Update: Codable & Sendable>: Sendable {
    public let id: UUID
    public let cursor: String
    public let update: Update
    public let requiresSnapshot: Bool

    public init(id: UUID, cursor: String, update: Update, requiresSnapshot: Bool = false) {
        self.id = id
        self.cursor = cursor
        self.update = update
        self.requiresSnapshot = requiresSnapshot
    }
}

public struct EncryptedAgentRelayPage<Update: Codable & Sendable>: Sendable {
    public let entries: [EncryptedAgentRelayEntry<Update>]
    public let cursor: String
    public let gap: Bool

    public init(entries: [EncryptedAgentRelayEntry<Update>], cursor: String, gap: Bool) {
        self.entries = entries
        self.cursor = cursor
        self.gap = gap
    }
}

public enum AgentRelayAccount {
    public static func tag(for account: String, domain: String = "rxcode-agent-relay/account/v1") -> String {
        Data(SHA256.hash(data: Data("\(domain)\0".utf8) + Data(account.utf8))).hexString
    }
}

public enum AgentRelayError: Error, Sendable, Equatable {
    case unavailable
    case http(Int)
    case invalidEvent
}

/// A separate, authenticated E2E-encrypted HTTPS lane for durable mobile-to-desktop
/// agent transcripts. The stream capability is derived independently from the
/// per-event encryption key.
public struct EncryptedAgentMessageRelay<Update: Codable & Sendable>: Sendable {
    public static var defaultAllowedHosts: Set<String> { ["relaycode.rxlab.app", "relay.rxlab.app"] }

    public let endpoint: URL
    public let identity: DeviceIdentity
    public let peer: Curve25519.KeyAgreement.PublicKey
    public let scope: String
    private let validate: @Sendable (Event, String) -> Bool

    public struct Event: Codable, Sendable {
        public let id: UUID
        public let update: Update
        public let requiresSnapshot: Bool

        public init(id: UUID, update: Update, requiresSnapshot: Bool = false) {
            self.id = id
            self.update = update
            self.requiresSnapshot = requiresSnapshot
        }
    }

    public struct Entry: Codable, Sendable {
        public let id: UUID
        public let cursor: String
        public let envelope: Data

        public init(id: UUID, cursor: String, envelope: Data) {
            self.id = id
            self.cursor = cursor
            self.envelope = envelope
        }
    }

    public struct Page: Codable, Sendable {
        public let entries: [Entry]
        public let cursor: String
        public let gap: Bool
    }

    private struct AppendBody: Encodable {
        let id: UUID
        let envelope: Data
    }

    private struct Appended: Decodable {
        let cursor: String
    }

    public init(
        endpoint: URL,
        identity: DeviceIdentity,
        peer: Curve25519.KeyAgreement.PublicKey,
        scope: String,
        validate: @escaping @Sendable (Event, String) -> Bool = { _, scope in !scope.isEmpty }
    ) {
        self.endpoint = endpoint
        self.identity = identity
        self.peer = peer
        self.scope = scope
        self.validate = validate
    }

    public static func endpoint(
        for relayURL: URL,
        allowedHosts: Set<String> = EncryptedAgentMessageRelay.defaultAllowedHosts
    ) -> URL? {
        guard let host = relayURL.host?.lowercased(),
              allowedHosts.contains(host),
              relayURL.scheme?.lowercased() == "wss",
              relayURL.port == nil || relayURL.port == 443,
              relayURL.user == nil, relayURL.password == nil else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/agent-messages"
        return components.url
    }

    public func streamCapability() throws -> String {
        let shared = try identity.privateKey.sharedSecretFromKeyAgreement(with: peer)
        let key = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(),
            sharedInfo: Data("rxcode-agent-relay/stream/v1\0".utf8) + Data(scope.utf8),
            outputByteCount: 32
        )
        return key.withUnsafeBytes { Data($0).hexString }
    }

    private func encryptionSalt(from sender: String, to recipient: String) -> Data {
        Data("rxcode-agent-relay/event/v1\0\(sender)\(recipient)\0\(scope)".utf8)
    }

    public func seal(_ event: Event) throws -> Data {
        guard validate(event, scope) else { throw AgentRelayError.invalidEvent }
        let from = identity.publicKeyHex
        let to = peer.rawRepresentation.hexString
        let sealed = try SessionCrypto.seal(
            plaintext: JSONEncoder().encode(event),
            sender: identity.privateKey,
            recipient: peer,
            salt: encryptionSalt(from: from, to: to)
        )
        return try JSONEncoder().encode(Envelope(to: to, from: from, nonce: sealed.nonce, ct: sealed.ciphertext))
    }

    public func open(_ entry: Entry) throws -> EncryptedAgentRelayEntry<Update> {
        let decoder = JSONDecoder()
        let envelope = try decoder.decode(Envelope.self, from: entry.envelope)
        guard envelope.v == 1, envelope.to == identity.publicKeyHex,
              envelope.from == peer.rawRepresentation.hexString,
              let nonce = envelope.nonceData, let ciphertext = envelope.ciphertextData,
              !entry.cursor.isEmpty else { throw AgentRelayError.invalidEvent }
        let plaintext = try SessionCrypto.open(
            ciphertext: ciphertext,
            nonce: nonce,
            recipient: identity.privateKey,
            sender: peer,
            salt: encryptionSalt(from: envelope.from, to: envelope.to)
        )
        let event = try decoder.decode(Event.self, from: plaintext)
        guard event.id == entry.id, validate(event, scope) else { throw AgentRelayError.invalidEvent }
        return EncryptedAgentRelayEntry(
            id: event.id,
            cursor: entry.cursor,
            update: event.update,
            requiresSnapshot: event.requiresSnapshot
        )
    }

    public func append(_ event: Event, token: String) async throws {
        var request = try request(url: endpoint, token: token)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(AppendBody(id: event.id, envelope: seal(event)))
        let response: Appended = try await Self.execute(request)
        guard !response.cursor.isEmpty else { throw AgentRelayError.invalidEvent }
    }

    public func read(after: String?, token: String) async throws -> EncryptedAgentRelayPage<Update> {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw AgentRelayError.unavailable
        }
        if let after, !after.isEmpty { components.queryItems = [URLQueryItem(name: "after", value: after)] }
        guard let url = components.url else { throw AgentRelayError.unavailable }
        let page: Page = try await Self.execute(try request(url: url, token: token))
        let expectedCursor = page.entries.last?.cursor ?? (page.gap ? "" : after ?? "")
        guard page.cursor == expectedCursor,
              Set(page.entries.map(\.cursor)).count == page.entries.count,
              Set(page.entries.map(\.id)).count == page.entries.count else { throw AgentRelayError.invalidEvent }
        return EncryptedAgentRelayPage(entries: try page.entries.map(open), cursor: page.cursor, gap: page.gap)
    }

    private func request(url: URL, token: String) throws -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(try streamCapability(), forHTTPHeaderField: "X-Agent-Stream")
        return request
    }

    private static func execute<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse else { throw AgentRelayError.unavailable }
        guard (200..<300).contains(http.statusCode) else { throw AgentRelayError.http(http.statusCode) }
        return try JSONDecoder().decode(Response.self, from: data)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
