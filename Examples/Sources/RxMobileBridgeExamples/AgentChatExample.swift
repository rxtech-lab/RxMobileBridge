import Foundation
import RxMobileBridge
import SwiftUI

/// Example mobile-to-desktop agent chat view combining `MobileAgentChatView`,
/// `AgentMessageOutbox`, and biometric history clearing confirmation.
@MainActor
public struct AgentChatExampleView: View {
    public let agent: BridgeAgentSummary
    @State private var messages: [BridgeAgentMessage]
    @State private var isStreaming = false
    @State private var confirmsClear = false
    @State private var outbox: AgentMessageOutbox<String>

    public init(
        agent: BridgeAgentSummary = BridgeAgentSummary(
            id: UUID(),
            displayName: "Builder",
            roleSummary: "Runs coding tasks and replies from your paired Mac.",
            modelLabel: "Claude Opus"
        ),
        peerHex: String = "demo-desktop-pubkey"
    ) {
        self.agent = agent
        _messages = State(initialValue: [
            BridgeAgentMessage(
                role: .user,
                content: "Check the test suite status on my Mac.",
                agentHasRead: true
            ),
            BridgeAgentMessage(
                role: .assistant,
                content: "All package tests are green."
            ),
        ])
        _outbox = State(initialValue: AgentMessageOutbox<String>(
            transport: .init(
                peer: { peerHex },
                waitUntilConnected: {},
                recognizesRepeats: { true },
                send: { message in
                    "session-\(message.agentID.uuidString)"
                },
                onDelivered: { _, _ in },
                sessionID: { $0 }
            )
        ))
    }

    public var body: some View {
        NavigationStack {
            MobileAgentChatView(
                agent: agent,
                messages: messages,
                pendingMessages: outbox.messages(for: agent.id).map { pending in
                    (
                        id: pending.id,
                        text: pending.text,
                        phase: pending.failure.map { .failed($0) } ?? .sending
                    )
                },
                route: .lan(rttMillis: 4),
                isStreaming: isStreaming,
                onSend: { text in
                    messages.append(BridgeAgentMessage(role: .user, content: text))
                    outbox.send(text, to: agent.id)
                },
                onStop: { isStreaming = false },
                onRetryPending: { outbox.retry($0) },
                onDeletePending: { outbox.remove($0) }
            )
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("Clear", systemImage: "trash", role: .destructive) {
                        confirmsClear = true
                    }
                }
            }
            .confirmClearingAgentMessages(isPresented: $confirmsClear, agentName: agent.displayName) {
                messages.removeAll()
                outbox.removeAll(for: agent.id)
            }
        }
    }
}
