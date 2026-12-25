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
    .package(url: "https://github.com/rxtech-lab/RxMobileBridge.git", from: "0.1.0"),
]
```
