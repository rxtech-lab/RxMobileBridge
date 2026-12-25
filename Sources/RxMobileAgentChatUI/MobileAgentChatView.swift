import RxMobileAgentChat
import RxMobilePairing
import RxMobilePairingUI
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Complete reusable mobile-to-desktop agent conversation view with empty intro
/// state, scrolling transcript, pending outgoing messages, and composer bar.
@MainActor
public struct MobileAgentChatView<TrailingComposer: View>: View {
    public let agent: BridgeAgentSummary
    public let messages: [BridgeAgentMessage]
    public let pendingMessages: [(id: UUID, text: String, phase: BridgeOutgoingSendPhase)]
    public let route: BridgeConnectionRoute?
    public let isStreaming: Bool
    public let onSend: (String) -> Void
    public let onStop: (() -> Void)?
    public let onRetryPending: ((UUID) -> Void)?
    public let onDeletePending: ((UUID) -> Void)?
    private let trailingComposer: (Binding<String>) -> TrailingComposer

    @State private var draft = ""

    public init(
        agent: BridgeAgentSummary,
        messages: [BridgeAgentMessage],
        pendingMessages: [(id: UUID, text: String, phase: BridgeOutgoingSendPhase)] = [],
        route: BridgeConnectionRoute? = nil,
        isStreaming: Bool = false,
        onSend: @escaping (String) -> Void,
        onStop: (() -> Void)? = nil,
        onRetryPending: ((UUID) -> Void)? = nil,
        onDeletePending: ((UUID) -> Void)? = nil,
        @ViewBuilder trailingComposer: @escaping (Binding<String>) -> TrailingComposer
    ) {
        self.agent = agent
        self.messages = messages
        self.pendingMessages = pendingMessages
        self.route = route
        self.isStreaming = isStreaming
        self.onSend = onSend
        self.onStop = onStop
        self.onRetryPending = onRetryPending
        self.onDeletePending = onDeletePending
        self.trailingComposer = trailingComposer
    }

    public var body: some View {
        VStack(spacing: 0) {
            if messages.isEmpty && pendingMessages.isEmpty {
                introductionView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(messages) { message in
                                AgentMessageBubbleView(
                                    message: message,
                                    hasTail: message.id == messages.last?.id,
                                    showsReadReceipt: message.id == messages.last(where: { $0.role == .user })?.id
                                )
                                .id(message.id)
                            }
                            ForEach(pendingMessages, id: \.id) { pending in
                                PendingOutgoingMessageView(
                                    text: pending.text,
                                    phase: pending.phase,
                                    onRetry: onRetryPending.map { handler in { handler(pending.id) } },
                                    onDelete: onDeletePending.map { handler in { handler(pending.id) } }
                                )
                                .id(pending.id)
                            }
                            if isStreaming {
                                HStack {
                                    ProgressView().controlSize(.small)
                                    Text("Thinking…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.leading, 8)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .defaultScrollAnchor(.bottom)
                    .onChange(of: messages.last?.id) { _, lastID in
                        if let lastID {
                            withAnimation { proxy.scrollTo(lastID, anchor: .bottom) }
                        }
                    }
                }
            }

            Divider()
            composerBar
        }
        .navigationTitle(agent.displayName)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if let route {
                ToolbarItem(placement: .automatic) {
                    ConnectionPathBadge(route: route)
                }
            }
        }
    }

    private var introductionView: some View {
        VStack(spacing: 14) {
            Image(systemName: agent.symbol)
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 72, height: 72)
                .background(.tint.opacity(0.12), in: Circle())
            Text(agent.displayName)
                .font(.title2.bold())
            Text(
                agent.roleSummary.isEmpty
                    ? String(localized: "Say hello to start the conversation. It carries on between your Mac and this device.")
                    : agent.roleSummary
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            if !agent.modelLabel.isEmpty {
                Label(agent.modelLabel, systemImage: "cpu")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message \(agent.displayName)…", text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 20))
                .onSubmit { submitIfNonEmpty() }

            trailingComposer($draft)

            if isStreaming, let onStop {
                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.red, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop")
            } else {
                Button(action: submitIfNonEmpty) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(canSend ? Color.accentColor : Color.secondary.opacity(0.4), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submitIfNonEmpty() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        draft = ""
        onSend(trimmed)
    }
}

public extension MobileAgentChatView where TrailingComposer == EmptyView {
    init(
        agent: BridgeAgentSummary,
        messages: [BridgeAgentMessage],
        pendingMessages: [(id: UUID, text: String, phase: BridgeOutgoingSendPhase)] = [],
        route: BridgeConnectionRoute? = nil,
        isStreaming: Bool = false,
        onSend: @escaping (String) -> Void,
        onStop: (() -> Void)? = nil,
        onRetryPending: ((UUID) -> Void)? = nil,
        onDeletePending: ((UUID) -> Void)? = nil
    ) {
        self.init(
            agent: agent,
            messages: messages,
            pendingMessages: pendingMessages,
            route: route,
            isStreaming: isStreaming,
            onSend: onSend,
            onStop: onStop,
            onRetryPending: onRetryPending,
            onDeletePending: onDeletePending,
            trailingComposer: { _ in EmptyView() }
        )
    }
}
