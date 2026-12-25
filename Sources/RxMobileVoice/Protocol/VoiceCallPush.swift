import CryptoKit
import Foundation
import RxMobilePairing

/// Registers, revokes, and delivers authenticated VoIP push notifications for paired voice calls.
public struct VoiceCallPushPair: Sendable {
    public static let defaultEndpointURL = URL(string: "https://www.flowcy.dev/api/v1/notifications/voice-calls")!
    public static let defaultSharedInfo = "RxCode VoIP delivery v1"

    public let id: UUID
    public let endpointURL: URL
    private let credential: String
    private let host: String
    private let endpoint: String

    public init(
        id: UUID,
        identity: DeviceIdentity,
        peer: String,
        isHost: Bool,
        endpointURL: URL = VoiceCallPushPair.defaultEndpointURL,
        sharedInfo: String = VoiceCallPushPair.defaultSharedInfo
    ) throws {
        guard let raw = Data(hexString: peer) else { throw URLError(.badURL) }
        let key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: raw)
        let shared = try identity.privateKey.sharedSecretFromKeyAgreement(with: key)
        let derived = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(id.uuidString.lowercased().utf8),
            sharedInfo: Data(sharedInfo.utf8),
            outputByteCount: 32
        )
        self.id = id
        self.endpointURL = endpointURL
        self.credential = derived.withUnsafeBytes { Data($0).hexString }
        self.host = isHost ? identity.publicKeyHex : peer
        self.endpoint = isHost ? peer : identity.publicKeyHex
    }

    public func register(token: Data, environment: String, accountToken: String? = nil) async throws {
        try await request("PUT", bearer: accountToken ?? credential, fields: [
            "id": id.uuidString,
            "host": host,
            "endpoint": endpoint,
            "token": token.hexString,
            "environment": environment,
            "credentialHash": Data(SHA256.hash(data: Data(credential.utf8))).hexString,
        ])
    }

    public func revoke() async throws {
        try await request("DELETE", bearer: credential, fields: ["id": id.uuidString])
    }

    public func deliver(_ invite: VoiceCallInvitation) async throws {
        guard invite.host == host, invite.origin == .agent, invite.endpoints.contains(endpoint),
              invite.expiresAt > .now else { throw URLError(.cancelled) }
        try await request("POST", bearer: credential, fields: [
            "id": id.uuidString,
            "host": host,
            "endpoint": endpoint,
            "callID": invite.id.uuidString,
            "caller": String(invite.title.prefix(100)),
            "expiresAt": String(Int(invite.expiresAt.timeIntervalSince1970)),
        ])
    }

    private func request(_ method: String, bearer: String, fields: [String: String]) async throws {
        var request = URLRequest(url: endpointURL, timeoutInterval: 8)
        request.httpMethod = method
        request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        let (_, response) = try await URLSession.shared.data(for: request, delegate: VoicePushRedirectPolicy())
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw URLError(.badServerResponse)
        }
    }
}

private final class VoicePushRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
