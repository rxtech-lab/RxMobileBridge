import Foundation
import Testing
@testable import RxMobileVoice
@testable import RxMobileVoiceUI

@Suite("Voice Calls and Dictation")
struct VoiceCallAndDictationTests {
    @Test("VoiceCallLedger accepts first endpoint and marks others answeredElsewhere")
    func callLedgerLifecycle() throws {
        var ledger = VoiceCallLedger()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let invite = VoiceCallInvitation(
            origin: .agent,
            host: "mac",
            endpoints: ["phone-1", "phone-2"],
            conversation: .pet(scope: "main"),
            title: "Assistant",
            expiresAt: now.addingTimeInterval(30)
        )
        let ringingOpt = ledger.invite(invite, now: now)
        let ringing = try #require(ringingOpt)
        #expect(ringing.phase == .ringing)

        let acceptedOpt = ledger.apply(.answer, id: invite.id, from: "phone-1", now: now.addingTimeInterval(5))
        let accepted = try #require(acceptedOpt)
        #expect(accepted.phase(for: "phone-1") == .accepted(endpoint: "phone-1"))
        #expect(accepted.phase(for: "phone-2") == .ended(.answeredElsewhere))

        let endedOpt = ledger.apply(.end, id: invite.id, from: "phone-1", now: now.addingTimeInterval(15))
        let ended = try #require(endedOpt)
        #expect(ended.phase == .ended(.hungUp))
    }

    @Test("VoiceCallEndpoint enforces host confirmation and reconciliation")
    func callEndpointReconciliation() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var ledger = VoiceCallLedger()
        let invite = VoiceCallInvitation(
            origin: .phone,
            host: "mac",
            endpoints: ["phone-1"],
            conversation: .thread(projectID: UUID(), sessionID: "s1", provider: "claude", workspaceID: "w1"),
            title: "Thread",
            expiresAt: now.addingTimeInterval(30)
        )
        let invitedOpt = ledger.invite(invite, now: now)
        _ = try #require(invitedOpt)
        let acceptedOpt = ledger.apply(.answer, id: invite.id, from: "phone-1", now: now.addingTimeInterval(1))
        let accepted = try #require(acceptedOpt)

        var endpoint = VoiceCallEndpoint(id: invite.id, host: "mac", endpoint: "phone-1", invitation: invite)
        let didAccept = endpoint.receive(.state(accepted), from: "mac", now: now.addingTimeInterval(2))
        #expect(didAccept)
        endpoint.setAudioActive(true, for: invite.id)
        #expect(endpoint.captureAllowed == true)

        endpoint.lostConnection()
        #expect(endpoint.captureAllowed == false)
        let reqIDOpt = endpoint.requestReconciliation(expectsEcho: true)
        let reqID = try #require(reqIDOpt)
        let didReconcile = endpoint.receive(.state(accepted.replying(to: reqID)), from: "mac", now: now.addingTimeInterval(3))
        #expect(didReconcile)
        #expect(endpoint.captureAllowed == true)
    }

    @Test("VoiceCallMedia validates audio-only DTLS-SRTP SDP fingerprints")
    func sdpFingerprintValidation() {
        let fp = (0..<32).map { String(format: "%02X", $0) }.joined(separator: ":")
        let validSDP = """
        v=0
        m=audio 9 UDP/TLS/RTP/SAVPF 111
        a=fingerprint:sha-256 \(fp)
        """
        #expect(VoiceCallMedia.fingerprint(of: validSDP) == fp)

        let videoSDP = """
        v=0
        m=video 9 UDP/TLS/RTP/SAVPF 96
        a=fingerprint:sha-256 \(fp)
        """
        #expect(VoiceCallMedia.fingerprint(of: videoSDP) == nil)
    }

    @Test("VoiceDuration formats mm:ss accurately")
    func voiceDurationFormatting() {
        #expect(VoiceDuration.format(0) == "0:00")
        #expect(VoiceDuration.format(65) == "1:05")
    }

    @Test("ComposerVoiceSession manages draft merging and discard")
    @MainActor
    func composerVoiceSessionDrafts() {
        let speech = ComposerSpeechRecognizer(authorizeSpeech: { .denied }, authorizeMicrophone: { false })
        let session = ComposerVoiceSession(speech: speech)
        speech.transcript = "dictated text"
        #expect(session.draft == "dictated text")
        let restored = session.discard()
        #expect(restored == "")
        #expect(session.mode == .idle)
    }
}
