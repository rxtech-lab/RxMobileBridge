import RxMobileAgentChat
import SwiftUI

/// Renders a single incoming or outgoing agent conversation bubble with optional
/// reply quote, attachment preview slot, and delivery/read caption.
@MainActor
public struct AgentMessageBubbleView<AttachmentContent: View>: View {
    public let message: BridgeAgentMessage
    public let hasTail: Bool
    public let showsReadReceipt: Bool
    private let attachmentView: (BridgeAgentAttachment) -> AttachmentContent

    public init(
        message: BridgeAgentMessage,
        hasTail: Bool = true,
        showsReadReceipt: Bool = false,
        @ViewBuilder attachmentView: @escaping (BridgeAgentAttachment) -> AttachmentContent
    ) {
        self.message = message
        self.hasTail = hasTail
        self.showsReadReceipt = showsReadReceipt
        self.attachmentView = attachmentView
    }

    private var isOutgoing: Bool { message.role == .user }

    public var body: some View {
        VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 4) {
            if let quote = message.replyQuote, !quote.isEmpty {
                Text(quote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            }

            if !message.attachments.isEmpty {
                VStack(alignment: isOutgoing ? .trailing : .leading, spacing: 6) {
                    ForEach(message.attachments) { attachment in
                        attachmentView(attachment)
                    }
                }
            }

            if !message.content.isEmpty {
                bubbleBody
            }

            if isOutgoing && showsReadReceipt && message.agentHasRead {
                Text("Read")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: isOutgoing ? .trailing : .leading)
    }

    private var bubbleBody: some View {
        let shape = AgentBubbleShape(isOutgoing: isOutgoing, hasTail: hasTail)
        return renderedText
            .padding(.horizontal, AgentBubbleMetrics.horizontalPadding)
            .padding(.vertical, AgentBubbleMetrics.verticalPadding)
            .padding(isOutgoing ? .trailing : .leading, AgentBubbleMetrics.tailWidth)
            .foregroundStyle(isOutgoing ? Color.white : Color.primary)
            .background(bubbleFill, in: shape)
            .textSelection(.enabled)
    }

    @ViewBuilder
    private var renderedText: some View {
        if let attributed = try? AttributedString(
            markdown: message.content,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
        } else {
            Text(message.content)
        }
    }

    private var bubbleFill: Color {
        if isOutgoing {
            return Color.accentColor
        }
        #if os(iOS)
        return Color(uiColor: .secondarySystemBackground)
        #else
        return Color(nsColor: .controlBackgroundColor)
        #endif
    }
}

public extension AgentMessageBubbleView where AttachmentContent == DefaultAgentAttachmentChip {
    init(
        message: BridgeAgentMessage,
        hasTail: Bool = true,
        showsReadReceipt: Bool = false
    ) {
        self.init(message: message, hasTail: hasTail, showsReadReceipt: showsReadReceipt) { attachment in
            DefaultAgentAttachmentChip(attachment: attachment)
        }
    }
}

@MainActor
public struct DefaultAgentAttachmentChip: View {
    public let attachment: BridgeAgentAttachment

    public init(attachment: BridgeAgentAttachment) {
        self.attachment = attachment
    }

    public var body: some View {
        Label(attachment.name, systemImage: attachment.kind == .image ? "photo" : "doc")
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}
