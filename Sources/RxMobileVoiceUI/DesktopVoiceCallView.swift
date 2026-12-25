#if os(macOS)
import AppKit
import RxMobileVoice
import SwiftUI

/// Standalone macOS voice call window content displaying caller info, status, mute, and hang-up controls.
@MainActor
public struct DesktopVoiceCallView: View {
    public let title: String
    public let subtitle: String?
    public let status: LocalizedStringKey
    public let isMuted: Bool
    public let canMute: Bool
    public let isActive: Bool
    public let failure: String?
    public let onToggleMute: () -> Void
    public let onHangUp: () -> Void
    public let onDismissFailure: () -> Void

    public init(
        title: String,
        subtitle: String? = nil,
        status: LocalizedStringKey,
        isMuted: Bool,
        canMute: Bool,
        isActive: Bool,
        failure: String? = nil,
        onToggleMute: @escaping () -> Void,
        onHangUp: @escaping () -> Void,
        onDismissFailure: @escaping () -> Void = {}
    ) {
        self.title = title
        self.subtitle = subtitle
        self.status = status
        self.isMuted = isMuted
        self.canMute = canMute
        self.isActive = isActive
        self.failure = failure
        self.onToggleMute = onToggleMute
        self.onHangUp = onHangUp
        self.onDismissFailure = onDismissFailure
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "phone.circle.fill")
                .font(.system(size: 60, weight: .light))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("voice-call-target")
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).foregroundStyle(.secondary)
            }
            Text(status)
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 18) {
                Button(isMuted ? "Unmute" : "Mute", systemImage: isMuted ? "mic.slash.fill" : "mic.fill") {
                    onToggleMute()
                }
                .disabled(!canMute)
                Button("Hang Up", systemImage: "phone.down.fill", role: .destructive, action: onHangUp)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("voice-call-hang-up")
            }
            .controlSize(.large)
            .padding(.top, 12)
        }
        .padding(32)
        .frame(minWidth: 360, maxWidth: .infinity, minHeight: 265, maxHeight: .infinity)
        .onChange(of: isActive) { _, active in
            if !active && failure == nil { onHangUp() }
        }
        .alert("Call Ended", isPresented: Binding(
            get: { failure != nil },
            set: { shown in
                if !shown {
                    onDismissFailure()
                    onHangUp()
                }
            }
        )) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
    }
}
#endif
