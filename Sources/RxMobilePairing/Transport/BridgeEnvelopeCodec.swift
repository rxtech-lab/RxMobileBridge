import Foundation
import CryptoKit
import os

/// Shared `Envelope` encode/decode used by every `BridgeTransport`.
public enum BridgeEnvelopeCodec<Payload: BridgePayload> {
    private static var logger: Logger {
        Logger(subsystem: "app.rxlab.RxMobileBridge", category: "EnvelopeCodec")
    }

    public enum DecodeResult: Sendable {
        case inbound(TransportInbound<Payload>)
        case deliveryFailed(toHex: String)
        case drop
    }

    public static func encode(
        _ payload: Payload,
        from identity: DeviceIdentity,
        to recipient: Curve25519.KeyAgreement.PublicKey
    ) throws -> Data {
        let plaintext = try JSONEncoder().encode(payload)
        let (nonce, ct) = try SessionCrypto.seal(
            plaintext: plaintext,
            sender: identity.privateKey,
            recipient: recipient
        )
        let envelope = Envelope(
            to: recipient.rawRepresentation.hexString,
            from: identity.publicKeyHex,
            nonce: nonce,
            ct: ct
        )
        return try JSONEncoder().encode(envelope)
    }

    public static func decode(_ raw: Data, localIdentity identity: DeviceIdentity) -> DecodeResult {
        let decoder = JSONDecoder()
        if let notice = try? decoder.decode(DeliveryFailedNotice.self, from: raw),
           notice.type == "delivery_failed" {
            return .deliveryFailed(toHex: notice.to)
        }
        guard let env = try? decoder.decode(Envelope.self, from: raw) else {
            logger.warning("[Codec] dropping non-envelope message bytes=\(raw.count, privacy: .public)")
            return .drop
        }
        guard let nonce = env.nonceData,
              let ct = env.ciphertextData,
              let fromRaw = Data(hexString: env.from),
              let fromKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: fromRaw)
        else {
            logger.warning("[Codec] dropping malformed envelope from=\(String(env.from.prefix(12)), privacy: .public)")
            return .drop
        }
        do {
            let plaintext = try SessionCrypto.open(
                ciphertext: ct,
                nonce: nonce,
                recipient: identity.privateKey,
                sender: fromKey
            )
            let payload = try decoder.decode(Payload.self, from: plaintext)
            return .inbound(TransportInbound(from: fromKey, fromHex: env.from, payload: payload))
        } catch {
            logger.warning("[Codec] dropping encrypted payload from=\(String(env.from.prefix(12)), privacy: .public) error=\(error.localizedDescription, privacy: .public)")
            return .drop
        }
    }
}
