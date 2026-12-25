import RxMobileAgentChat
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Outgoing message bubble displayed while a message is uploading, sending, or failed.
@MainActor
public struct PendingOutgoingMessageView: View {
    public let text: String
    public let attachments: [BridgeAgentAttachment]
    public let progress: Double
    public let phase: BridgeOutgoingSendPhase
    public let onRetry: (() -> Void)?
    public let onDelete: (() -> Void)?

    public init(
        text: String,
        attachments: [BridgeAgentAttachment] = [],
        progress: Double = 0,
        phase: BridgeOutgoingSendPhase,
        onRetry: (() -> Void)? = nil,
        onDelete: (() -> Void)? = nil
    ) {
        self.text = text
        self.attachments = attachments
        self.progress = progress
        self.phase = phase
        self.onRetry = onRetry
        self.onDelete = onDelete
    }

    private var isInFlight: Bool { phase == .uploading || phase == .sending }
    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if isFailed, let onRetry {
                Button {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    onRetry()
                } label: {
                    bubbleContent
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Try Again", systemImage: "arrow.clockwise") { onRetry() }
                    if let onDelete {
                        Button("Delete Message", systemImage: "trash", role: .destructive) { onDelete() }
                    }
                }
                .accessibilityHint("Sends the message again")
                .accessibilityIdentifier("agent-pending-attachment-retry")
            } else {
                bubbleContent
            }
            statusLine
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(attachments.isEmpty ? "agent-pending-message" : "agent-pending-attachment")
    }

    private var bubbleContent: some View {
        VStack(alignment: .trailing, spacing: 4) {
            AgentMessageBubbleView(
                message: BridgeAgentMessage(role: .user, content: text, attachments: attachments),
                hasTail: false
            )
            if isInFlight {
                ProgressView(value: attachments.isEmpty ? nil : progress)
                    .progressViewStyle(.linear)
                    .frame(width: 140)
                    .padding(.trailing, 8)
            }
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch phase {
        case .uploading:
            Text("Uploading…")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.trailing, 4)
        case .sending:
            Text("Sending…")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.trailing, 4)
        case .delivered:
            Text("Delivered")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.trailing, 4)
        case .failed(let reason):
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.circle.fill")
                Text(reason.isEmpty ? String(localized: "Not Delivered · Tap to Retry") : reason)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(.red)
            .padding(.trailing, 4)
        }
    }
}
