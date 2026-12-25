#if os(iOS)
import AVFAudio
import RxMobileVoice
import SwiftUI
import UIKit

public extension View {
    func mobileVoiceCallPresentation<Avatar: View>(
        calls: MobileCallCoordinator,
        isVisible: Bool = true,
        @ViewBuilder avatar: @escaping (VoiceCallEndpoint?) -> Avatar
    ) -> some View {
        modifier(MobileCallPresentationModifier(calls: calls, isVisible: isVisible, avatar: avatar))
    }

    func mobileVoiceCallPresentation(
        calls: MobileCallCoordinator,
        isVisible: Bool = true
    ) -> some View {
        mobileVoiceCallPresentation(calls: calls, isVisible: isVisible) { _ in
            Image(systemName: "waveform")
        }
    }
}

@MainActor
private struct MobileCallPresentationModifier<Avatar: View>: ViewModifier {
    let calls: MobileCallCoordinator
    let isVisible: Bool
    let avatar: (VoiceCallEndpoint?) -> Avatar
    @State private var callScreenIsUp = false

    private var isPresented: Binding<Bool> {
        Binding(get: { isVisible && calls.showing }, set: {
            if isVisible { calls.showing = $0 }
        })
    }

    func body(content: Content) -> some View {
        presented(content)
            .alert("Voice Call", isPresented: Binding(
                get: { isVisible && !calls.showing && !callScreenIsUp && calls.failure != nil },
                set: { if isVisible && !$0 { calls.failure = nil } }
            )) {
                Button("OK") {}
            } message: {
                Text(calls.failure ?? "")
            }
    }

    @ViewBuilder
    private func presented(_ content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            content.fullScreenCover(isPresented: isPresented, onDismiss: { callScreenIsUp = false }) {
                MobileVoiceCallView(calls: calls, avatar: { avatar(calls.current) })
                    .onAppear { callScreenIsUp = true }
            }
        } else {
            content.sheet(isPresented: isPresented, onDismiss: { callScreenIsUp = false }) {
                MobileVoiceCallView(calls: calls, avatar: { avatar(calls.current) })
                    .onAppear { callScreenIsUp = true }
            }
        }
    }
}

/// Full-screen iOS in-call view with mute, audio route picker, duration timer, minimize, and hang up.
@MainActor
public struct MobileVoiceCallView<Avatar: View>: View {
    public let calls: MobileCallCoordinator
    private let avatar: () -> Avatar

    public init(
        calls: MobileCallCoordinator,
        @ViewBuilder avatar: @escaping () -> Avatar
    ) {
        self.calls = calls
        self.avatar = avatar
    }

    private var statusText: LocalizedStringKey? {
        if !calls.hasConnected { return "Connecting…" }
        if !calls.connected || calls.current?.hostConfirmed != true { return "Reconnecting…" }
        return nil
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Minimize", systemImage: "chevron.down") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    calls.showing = false
                }
                .labelStyle(.iconOnly)
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .accessibilityLabel("Minimize call")
                .accessibilityIdentifier("mobile-call-minimize")
                Spacer()
            }
            .padding(.horizontal)

            VStack(spacing: 10) {
                avatar()
                    .font(.system(size: 44, weight: .medium))
                    .frame(width: 104, height: 104)
                    .background(.white.opacity(0.18), in: .circle)
                    .accessibilityHidden(true)
                    .padding(.bottom, 8)
                Text(calls.title)
                    .font(.largeTitle)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .accessibilityIdentifier("mobile-voice-call-target")
                status
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.7))
                    .accessibilityIdentifier("mobile-voice-call-status")
            }
            .padding(.horizontal, 24)
            .padding(.top, 32)

            Spacer(minLength: 24)

            HStack(spacing: 40) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    calls.requestMute()
                } label: {
                    CallControlCircle(
                        title: "Mute",
                        systemImage: calls.muted ? "mic.slash.fill" : "mic.slash",
                        isOn: calls.muted
                    )
                }
                .disabled(!calls.hasConnected)
                .opacity(calls.hasConnected ? 1 : 0.45)
                .accessibilityLabel(calls.muted ? "Unmute" : "Mute")
                .accessibilityIdentifier("mobile-call-mute")

                Menu {
                    Button("Speaker", systemImage: "speaker.wave.3.fill") { selectRoute(.speaker) }
                    ForEach(AVAudioSession.sharedInstance().availableInputs ?? [], id: \.uid) { input in
                        Button(input.portName) { selectRoute(.input(input.uid)) }
                    }
                } label: {
                    CallControlCircle(
                        title: "Audio",
                        systemImage: calls.onSpeaker ? "speaker.wave.3.fill" : "speaker.wave.2.fill",
                        isOn: calls.onSpeaker
                    )
                }
                .accessibilityLabel("Audio route")
                .accessibilityIdentifier("mobile-call-audio-route")
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                calls.requestEnd()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 76, height: 76)
                    .background(.red, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hang Up")
            .accessibilityIdentifier("mobile-call-hang-up")
            .padding(.top, 36)
            .padding(.bottom, 48)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(
                colors: [Color(white: 0.22), Color(white: 0.06)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        .environment(\.colorScheme, .dark)
        .alert("Voice Call", isPresented: Binding(
            get: { calls.showing && calls.failure != nil },
            set: { if !$0 { calls.failure = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(calls.failure ?? "")
        }
    }

    @ViewBuilder
    private var status: some View {
        if let statusText {
            Text(statusText)
        } else if let started = calls.connectedAt {
            TimelineView(.periodic(from: started, by: 1)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(started)))
                Text(VoiceDuration.format(TimeInterval(elapsed)))
                    .monospacedDigit()
            }
        } else {
            Text("Connected")
        }
    }

    private func selectRoute(_ route: MobileCallAudioRoute) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        calls.selectRoute(route)
    }
}

public extension MobileVoiceCallView where Avatar == Image {
    init(calls: MobileCallCoordinator) {
        self.init(calls: calls) { Image(systemName: "waveform") }
    }
}

@MainActor
private struct CallControlCircle: View {
    let title: LocalizedStringKey
    let systemImage: String
    let isOn: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(isOn ? .black : .white)
                .frame(width: 68, height: 68)
                .background(isOn ? .white : .white.opacity(0.18), in: .circle)
            Text(title)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
        }
    }
}
#endif
