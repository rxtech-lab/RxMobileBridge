import Foundation
import RxMobileBridge
import SwiftUI

#if os(macOS)
/// Example macOS voice dictation composer + desktop voice call window.
@MainActor
public struct MacVoiceAndCallingExampleView: View {
    @State private var draft = ""
    @State private var voice = ComposerVoiceSession()
    @State private var callHost = DesktopCallHost()
    @State private var isMuted = false

    public init() {}

    public var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 8) {
                TextField("Ask your agent…", text: $draft)
                    .textFieldStyle(.roundedBorder)
                DesktopVoiceButton(session: voice, draft: draft)
            }
            .desktopVoiceInput(session: voice, text: $draft, onSend: {
                draft = ""
            })

            if let active = callHost.active {
                DesktopVoiceCallView(
                    title: active.invitation.title,
                    subtitle: "Paired iPhone",
                    status: active.phase == .ringing ? "Ringing iPhone…" : "Connected",
                    isMuted: isMuted,
                    canMute: true,
                    isActive: true,
                    onToggleMute: { isMuted.toggle() },
                    onHangUp: { callHost.end(active.invitation.id, reason: .hungUp) }
                )
            }
        }
        .padding()
    }
}
#endif

#if os(iOS)
/// Example iOS voice dictation composer + CallKit/WebRTC voice calling flow.
@MainActor
public struct MobileVoiceAndCallingExampleView: View {
    public let hostPubkeyHex: String
    @State private var draft = ""
    @State private var voice = ComposerVoiceSession(
        speech: ComposerSpeechRecognizer(audioSession: MobileAudioSession.shared)
    )
    @State private var calls = MobileCallCoordinator()

    public init(hostPubkeyHex: String) {
        self.hostPubkeyHex = hostPubkeyHex
    }

    public var body: some View {
        VStack(spacing: 16) {
            Button("Call Agent", systemImage: "phone.fill") {
                let target = VoiceCallTarget(
                    conversation: .thread(projectID: UUID(), sessionID: "session-1", provider: "claude"),
                    title: "Builder"
                )
                calls.dial(target, name: "Builder", hostPubkeyHex: hostPubkeyHex)
            }
            .buttonStyle(.borderedProminent)

            HStack(spacing: 8) {
                switch voice.mode {
                case .idle:
                    TextField("Message…", text: $draft)
                        .textFieldStyle(.roundedBorder)
                    MobileVoiceMicButton(
                        text: $draft,
                        session: voice,
                        isDisabled: calls.current != nil
                    )
                case .recording:
                    VoiceRecordingContent(session: voice)
                case .review:
                    VoiceReviewContent(
                        session: voice,
                        canSend: true,
                        onSend: {
                            draft = voice.draft
                            voice.endReview()
                        },
                        onEdit: {
                            draft = voice.draft
                            voice.endReview()
                        }
                    )
                }
            }
            .mobileVoiceInput(session: voice, text: $draft)
        }
        .padding()
        .mobileVoiceCallPresentation(calls: calls)
        .task {
            calls.bind(environment: MobileCallEnvironment(
                localPublicKeyHex: { "local-phone-pubkey-hex" },
                pairedHosts: {
                    [.init(
                        pubkeyHex: hostPubkeyHex,
                        voiceCalls: VoiceCallCapabilities(outgoing: true, incoming: true),
                        isActive: true
                    )]
                },
                sendControl: { _, _ in
                    // Send VoiceCallControl through BridgeSyncClient
                },
                sendMedia: { _, _ in
                    // Send VoiceCallMedia through BridgeSyncClient
                }
            ))
        }
    }
}
#endif
