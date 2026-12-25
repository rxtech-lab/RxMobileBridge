# RxMobileBridge

Reusable Swift package for end-to-end encrypted mobile-to-desktop pairing, agent chat relay & UI, on-device voice dictation, and WebRTC/CallKit voice calling across macOS and iOS.

## Modules

- **`RxMobilePairing`**: Curve25519 Keychain identity, ChaCha20-Poly1305 E2E envelope sealing, QR/deeplink pairing tokens, multi-path transport (WebSocket relay, Bonjour LAN direct TCP, NAT-PMP WAN direct TCP, automatic failover), and connection route modeling.
- **`RxMobilePairingUI`**: SwiftUI pairing surfaces for macOS (QR code sheet with live countdown and approval flow) and iOS (camera QR scanner, photo library QR decoder, pairing onboarding flow, paired computers manager, and connection path badge).
- **`RxMobileAgentChat`**: Durable encrypted HTTP message relay lane, gap-aware paginated history merging, bounded coalescing delivery queue, serialized disk cache, and persistent per-agent outgoing outbox.
- **`RxMobileAgentChatUI`**: Reusable iMessage-style agent conversation bubbles, pending outgoing message/attachment rows with retry & delete, biometric clear-history confirmation, and a complete mobile-to-desktop agent chat view.
- **`RxMobileVoice`**: Voice call signaling protocol, host call ledger, phone endpoint state machine, DTLS-SRTP audio-only WebRTC peer (`PairedVoicePeer`), macOS software `RTCAudioDevice` (`PairedVoiceAudioDevice`), VoIP push registration/delivery (`VoiceCallPushPair`), iOS `AVAudioSession` & CallKit coordinator, and on-device speech dictation (`ComposerSpeechRecognizer`, `ComposerVoiceSession`).
- **`RxMobileVoiceUI`**: SwiftUI voice dictation bars and language pickers for macOS & iOS, full-screen/sheet iOS in-call view, and macOS desktop call window.
- **`RxMobileBridge`**: Umbrella module re-exporting all of the above.

## Requirements

- macOS 26.0+ / iOS 26.0+
- Swift 6.2+

## Installation

Add `RxMobileBridge` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/rxtech-lab/RxMobileBridge.git", from: "0.1.2"),
]
```

Then link either the umbrella product `RxMobileBridge` or individual granular products (`RxMobilePairing`, `RxMobilePairingUI`, `RxMobileAgentChat`, `RxMobileAgentChatUI`, `RxMobileVoice`, `RxMobileVoiceUI`).

---

## Code Examples

Compilable Swift examples for both macOS and iOS live in [`Examples/`](Examples/).

### 1. Mobile-to-Desktop Pairing & Encrypted Sync

#### Start an E2E-encrypted multi-path client

```swift
import Foundation
import RxMobilePairing

let identity = try DeviceIdentity.loadOrCreate(service: "com.example.myapp.deviceKey")
let relayURL = URL(string: "wss://relay.rxlab.app")!
let client = BridgeSyncClient<DefaultBridgePayload>(
    identity: identity,
    relayURL: relayURL,
    directPathsEnabled: true
)

await client.start()

Task {
    for await event in await client.events() {
        switch event {
        case .stateChanged(let state):
            print("Relay state:", state)
        case .inbound(let inbound):
            print("Decrypted payload from \(inbound.fromHex):", inbound.payload.logName)
        case .pathChanged(let peerHex, let path, let rttMillis):
            print("Path to \(peerHex): \(path) (\(rttMillis ?? 0) ms)")
        case .deliveryFailed(let toHex):
            print("Peer offline:", toHex)
        }
    }
}
```

#### Desktop QR pairing sheet (macOS)

```swift
#if os(macOS)
import RxMobilePairing
import RxMobilePairingUI
import SwiftUI

struct MacPairingExampleView: View {
    let identity: DeviceIdentity
    let servers: [BridgeRelayServer]
    @State private var pendingRequest: PairRequestPayload?

    var body: some View {
        DesktopPairingSheet(
            servers: servers,
            connectedServerIDs: Set(servers.map(\.id)),
            pendingRequest: pendingRequest,
            appDisplayName: "MyApp",
            beginPairing: { server in
                PairingToken(
                    relayURL: server.url,
                    desktopPubkeyHex: identity.publicKeyHex,
                    oneTimeSecretHex: PairingToken.makeOneTimeSecret(),
                    expiresAt: Date.now.addingTimeInterval(300),
                    desktopName: Host.current().localizedName ?? "Mac"
                )
            },
            acceptPairing: {
                // Send `.pairAck(PairAckPayload(accepted: true, desktopName: ...))`
                pendingRequest = nil
            },
            cancelPairing: {
                pendingRequest = nil
            }
        )
    }
}
#endif
```

#### Mobile QR onboarding & paired computers manager (iOS)

```swift
#if os(iOS)
import RxMobilePairing
import RxMobilePairingUI
import SwiftUI

struct PhonePairingExampleView: View {
    @State private var status: BridgePairingStatus = .idle
    @State private var computers: [PairedComputerRecord] = []
    @State private var activeID: String?

    var body: some View {
        MobilePairingOnboardingView(
            appName: "MyApp",
            pairingStatus: status,
            onPair: { token, deviceName in
                status = .inProgress
                // Connect to token.relayURL, addPeer(token.desktopPubkeyHex), and send .pairRequest(...)
                status = .idle
            },
            onCancel: { status = .idle },
            onDismissError: { status = .idle }
        )
    }
}
#endif
```

---

### 2. Mobile-to-Desktop Agent Chat & Outbox

#### Persistent outgoing outbox + durable encrypted relay

```swift
import Foundation
import RxMobileAgentChat
import RxMobilePairing

@MainActor
func makeAgentOutbox(
    peerHex: String,
    sendToDesktop: @escaping @MainActor (AgentMessageOutbox<String>.Message) async throws -> String
) -> AgentMessageOutbox<String> {
    AgentMessageOutbox<String>(
        transport: .init(
            peer: { peerHex },
            waitUntilConnected: {},
            recognizesRepeats: { true },
            send: sendToDesktop,
            onDelivered: { message, sessionID in
                print("Delivered '\(message.text)' to session \(sessionID)")
            },
            sessionID: { $0 }
        )
    )
}
```

#### Reusable mobile agent chat UI

```swift
import RxMobileAgentChat
import RxMobileAgentChatUI
import RxMobilePairing
import SwiftUI

struct AgentChatExampleView: View {
    let agent = BridgeAgentSummary(
        id: UUID(),
        displayName: "Builder",
        roleSummary: "Helps build and review code on your paired Mac.",
        modelLabel: "Claude Opus"
    )
    @State private var messages: [BridgeAgentMessage] = [
        BridgeAgentMessage(role: .user, content: "Check the build status on my Mac.", agentHasRead: true),
        BridgeAgentMessage(role: .assistant, content: "All unit tests passed on `main`."),
    ]
    @State private var confirmsClear = false

    var body: some View {
        NavigationStack {
            MobileAgentChatView(
                agent: agent,
                messages: messages,
                route: .lan(rttMillis: 4),
                isStreaming: false,
                onSend: { text in
                    messages.append(BridgeAgentMessage(role: .user, content: text))
                }
            )
            .confirmClearingAgentMessages(isPresented: $confirmsClear, agentName: agent.displayName) {
                messages.removeAll()
            }
        }
    }
}
```

---

### 3. Voice Chat (On-Device Dictation)

#### macOS composer voice dictation

```swift
#if os(macOS)
import RxMobileVoice
import RxMobileVoiceUI
import SwiftUI

struct MacVoiceComposerExample: View {
    @State private var text = ""
    @State private var voice = ComposerVoiceSession()

    var body: some View {
        HStack(spacing: 8) {
            TextField("Ask your agent…", text: $text)
                .textFieldStyle(.roundedBorder)
            DesktopVoiceButton(session: voice, draft: text)
        }
        .desktopVoiceInput(session: voice, text: $text, onSend: {
            print("Sending dictated message:", text)
            text = ""
        })
        .padding()
    }
}
#endif
```

#### iOS composer voice dictation

```swift
#if os(iOS)
import RxMobileVoice
import RxMobileVoiceUI
import SwiftUI

struct PhoneVoiceComposerExample: View {
    @State private var text = ""
    @State private var voice = ComposerVoiceSession(
        speech: ComposerSpeechRecognizer(audioSession: MobileAudioSession.shared)
    )

    var body: some View {
        HStack(spacing: 8) {
            switch voice.mode {
            case .idle:
                TextField("Message…", text: $text)
                MobileVoiceMicButton(text: $text, session: voice)
            case .recording:
                VoiceRecordingContent(session: voice)
            case .review:
                VoiceReviewContent(
                    session: voice,
                    canSend: true,
                    onSend: {
                        text = voice.draft
                        voice.endReview()
                    },
                    onEdit: {
                        text = voice.draft
                        voice.endReview()
                    }
                )
            }
        }
        .mobileVoiceInput(session: voice, text: $text)
        .padding()
    }
}
#endif
```

---

### 4. Voice Calling (WebRTC + CallKit)

#### iOS CallKit + WebRTC coordinator & call screen

```swift
#if os(iOS)
import RxMobileVoice
import RxMobileVoiceUI
import SwiftUI

struct PhoneVoiceCallExampleView: View {
    @State private var calls = MobileCallCoordinator()
    let hostPubkeyHex: String

    var body: some View {
        Button("Call Agent", systemImage: "phone.fill") {
            let target = VoiceCallTarget(
                conversation: .thread(projectID: UUID(), sessionID: "session-1", provider: "claude"),
                title: "Builder"
            )
            calls.dial(target, name: "Builder", hostPubkeyHex: hostPubkeyHex)
        }
        .mobileVoiceCallPresentation(calls: calls)
        .task {
            calls.bind(environment: MobileCallEnvironment(
                localPublicKeyHex: { "local-pubkey-hex" },
                pairedHosts: {
                    [.init(
                        pubkeyHex: hostPubkeyHex,
                        voiceCalls: VoiceCallCapabilities(outgoing: true, incoming: true),
                        isActive: true
                    )]
                },
                sendControl: { control, host in
                    // Forward VoiceCallControl over BridgeSyncClient to `host`
                },
                sendMedia: { media, host in
                    // Forward VoiceCallMedia over BridgeSyncClient to `host`
                }
            ))
        }
    }
}
#endif
```

#### macOS desktop call host & call window

```swift
#if os(macOS)
import RxMobileVoice
import RxMobileVoiceUI
import SwiftUI

struct MacVoiceCallExampleView: View {
    @State private var host = DesktopCallHost()
    @State private var isMuted = false

    var body: some View {
        DesktopVoiceCallView(
            title: host.active?.invitation.title ?? "Builder",
            subtitle: "Paired iPhone",
            status: host.active?.phase == .ringing ? "Ringing iPhone…" : "Connected",
            isMuted: isMuted,
            canMute: host.active != nil,
            isActive: host.active != nil,
            onToggleMute: { isMuted.toggle() },
            onHangUp: {
                if let id = host.active?.invitation.id {
                    host.end(id, reason: .hungUp)
                }
            }
        )
    }
}
#endif
```

---

### 5. Adopting Custom Payloads

Conform your own application payload enum to `BridgePayload` to reuse the full E2E relay + LAN/WAN direct transport stack without changing your wire schema:

```swift
import RxMobilePairing

enum MyAppPayload: BridgePayload {
    case ping(PingPayload)
    case iceCandidates(ICECandidatesPayload)
    case iceSelected(ICESelectedPayload)

    var logName: String {
        switch self {
        case .ping: "ping"
        case .iceCandidates: "ice_candidates"
        case .iceSelected: "ice_selected"
        }
    }

    var iceCandidatesPayload: ICECandidatesPayload? {
        if case .iceCandidates(let value) = self { return value }
        return nil
    }

    var iceSelectedPayload: ICESelectedPayload? {
        if case .iceSelected(let value) = self { return value }
        return nil
    }
}
```
