#if os(iOS)
import AVFoundation
import RxMobileVoice
import SwiftUI
import UIKit

public extension View {
    /// Language sheet, permission alerts, draft syncing and audio lifecycle for an iOS voice composer.
    func mobileVoiceInput(
        session: ComposerVoiceSession,
        text: Binding<String>,
        onTap: @escaping () -> Void = { UIImpactFeedbackGenerator(style: .light).impactOccurred() },
        onError: @escaping () -> Void = { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    ) -> some View {
        modifier(MobileVoiceInputModifier(text: text, session: session, onTap: onTap, onError: onError))
    }
}

@MainActor
private struct MobileVoiceInputModifier: ViewModifier {
    @Binding var text: String
    var session: ComposerVoiceSession
    let onTap: () -> Void
    let onError: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @AppStorage(VoiceLocale.storageKey) private var localeIdentifier = Locale.current.identifier

    func body(content: Content) -> some View {
        @Bindable var session = session
        content
            .sheet(isPresented: $session.showingSettings, onDismiss: {
                if session.mode == .recording { session.resume(locale: localeIdentifier) }
            }) {
                NavigationStack {
                    VoiceLanguageView(selection: $localeIdentifier, onSelection: onTap)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { onTap(); session.showingSettings = false }
                            }
                        }
                }
            }
            .alert("Voice Input Unavailable", isPresented: Binding(
                get: { session.speech.errorMessage != nil },
                set: { if !$0 { session.speech.errorMessage = nil } }
            )) {
                Button("Language Settings") { session.openSettings() }
                if session.speech.needsSettings {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                Button("OK", role: .cancel) { session.speech.errorMessage = nil }
            } message: {
                Text(session.speech.errorMessage ?? "")
            }
            .onChange(of: session.speech.transcript) { _, _ in
                if session.mode == .recording { text = session.draft }
            }
            .onChange(of: session.speech.phase) { _, phase in
                if phase == .idle { session.captureEnded() }
            }
            .onChange(of: session.speech.errorMessage) { _, message in
                if message != nil { onError() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { session.interrupt() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
                session.interrupt()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
                if let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                   reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    session.interrupt()
                }
            }
            .onDisappear {
                guard session.mode == .recording else { return }
                text = session.draft
                _ = session.discard()
            }
    }
}

@MainActor
public struct MobileComposerSideButton: View {
    public let title: LocalizedStringKey
    public let systemImage: String
    public var tint: Color?
    public let action: () -> Void

    public init(title: LocalizedStringKey, systemImage: String, tint: Color? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint ?? .primary)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
                .glassEffect(.regular.tint(tint?.opacity(0.2)).interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

@MainActor
public struct MobileVoiceMicButton: View {
    @Binding public var text: String
    public var session: ComposerVoiceSession
    public var isDisabled: Bool
    @AppStorage(VoiceLocale.storageKey) private var localeIdentifier = Locale.current.identifier

    public init(text: Binding<String>, session: ComposerVoiceSession, isDisabled: Bool = false) {
        _text = text
        self.session = session
        self.isDisabled = isDisabled
    }

    public var body: some View {
        VoiceComposerButton("Voice Input", systemImage: "waveform") {
            session.begin(draft: text, locale: localeIdentifier)
        }
        .accessibilityIdentifier("voice-input-button")
        .disabled(isDisabled)
        .contextMenu {
            Button("Recognition Language", systemImage: "globe") { session.openSettings() }
        }
    }
}
#endif
