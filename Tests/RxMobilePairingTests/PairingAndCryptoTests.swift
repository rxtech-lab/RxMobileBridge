import CryptoKit
import Foundation
import Testing
@testable import RxMobilePairing

@Suite("Pairing and Crypto")
struct PairingAndCryptoTests {
    @Test("PairingToken roundtrips via HTTPS deeplink and legacy scheme")
    func pairingTokenRoundtrip() throws {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let token = PairingToken(
            relayURL: "wss://relay.rxlab.app",
            desktopPubkeyHex: key.publicKey.rawRepresentation.hexString,
            oneTimeSecretHex: PairingToken.makeOneTimeSecret(),
            issuedAt: Date(timeIntervalSince1970: 1_700_000_000),
            expiresAt: Date(timeIntervalSince1970: 1_700_000_300),
            desktopName: "Studio Mac"
        )

        let deeplink = try token.qrString()
        #expect(deeplink.hasPrefix("https://code.rxlab.app/pair?"))
        let parsedDeeplink = try PairingToken.parse(deeplink)
        #expect(parsedDeeplink == token)
        #expect(parsedDeeplink.desktopPublicKey?.rawRepresentation == key.publicKey.rawRepresentation)

        let legacy = try token.legacyQRString()
        #expect(legacy.hasPrefix("rxcode-pair:"))
        let parsedLegacy = try PairingToken.parse(legacy)
        #expect(parsedLegacy == token)
    }

    @Test("SessionCrypto seals and opens symmetrically across both peers")
    func sessionCryptoRoundtrip() throws {
        let alice = DeviceIdentity(privateKey: Curve25519.KeyAgreement.PrivateKey())
        let bob = DeviceIdentity(privateKey: Curve25519.KeyAgreement.PrivateKey())
        let plaintext = Data("hello paired world".utf8)

        let (nonce, ct) = try SessionCrypto.seal(
            plaintext: plaintext,
            sender: alice.privateKey,
            recipient: bob.publicKey
        )
        let opened = try SessionCrypto.open(
            ciphertext: ct,
            nonce: nonce,
            recipient: bob.privateKey,
            sender: alice.publicKey
        )
        #expect(opened == plaintext)
    }

    @Test("BridgeEnvelopeCodec encodes and decodes DefaultBridgePayload and delivery_failed")
    func envelopeCodecRoundtrip() throws {
        let desktop = DeviceIdentity(privateKey: Curve25519.KeyAgreement.PrivateKey())
        let mobile = DeviceIdentity(privateKey: Curve25519.KeyAgreement.PrivateKey())
        let request = DefaultBridgePayload.pairRequest(
            PairRequestPayload(
                mobilePubkeyHex: mobile.publicKeyHex,
                displayName: "iPhone",
                platform: "iOS",
                appVersion: "1.0"
            )
        )
        let raw = try BridgeEnvelopeCodec<DefaultBridgePayload>.encode(request, from: mobile, to: desktop.publicKey)
        let decoded = BridgeEnvelopeCodec<DefaultBridgePayload>.decode(raw, localIdentity: desktop)
        guard case .inbound(let inbound) = decoded else {
            Issue.record("Expected inbound payload")
            return
        }
        #expect(inbound.fromHex == mobile.publicKeyHex)
        #expect(inbound.payload == request)

        let failedRaw = try JSONEncoder().encode(DeliveryFailedNotice(to: mobile.publicKeyHex))
        let failedDecoded = BridgeEnvelopeCodec<DefaultBridgePayload>.decode(failedRaw, localIdentity: desktop)
        guard case .deliveryFailed(let toHex) = failedDecoded else {
            Issue.record("Expected deliveryFailed")
            return
        }
        #expect(toHex == mobile.publicKeyHex)
    }

    @Test("BridgeConnectionRoute prefers direct LAN/WAN over relay state")
    func connectionRouteResolution() {
        #expect(
            BridgeConnectionRoute.resolve(
                path: .directLAN,
                rttMillis: 4,
                connectionState: .disconnected,
                relayHost: "relay.rxlab.app"
            ) == .lan(rttMillis: 4)
        )
        #expect(
            BridgeConnectionRoute.resolve(
                path: .relay,
                rttMillis: nil,
                connectionState: .connected,
                relayHost: "relay.rxlab.app"
            ) == .relay(host: "relay.rxlab.app")
        )
    }
}
