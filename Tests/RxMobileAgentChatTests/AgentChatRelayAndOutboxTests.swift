import CryptoKit
import Foundation
import RxMobilePairing
import Testing
@testable import RxMobileAgentChat

@Suite("Agent Chat Relay, History, and Outbox")
struct AgentChatRelayAndOutboxTests {
    struct TestUpdate: Codable, Sendable, Equatable {
        let sessionID: String
        let text: String
    }

    @Test("EncryptedAgentMessageRelay seals and opens with deterministic stream capability")
    func agentMessageRelaySealing() throws {
        let desktop = DeviceIdentity(privateKey: Curve25519.KeyAgreement.PrivateKey())
        let mobile = DeviceIdentity(privateKey: Curve25519.KeyAgreement.PrivateKey())
        let endpoint = try #require(EncryptedAgentMessageRelay<TestUpdate>.endpoint(for: URL(string: "wss://relay.rxlab.app")!))
        #expect(endpoint.absoluteString == "https://relay.rxlab.app/agent-messages")

        let senderRelay = EncryptedAgentMessageRelay<TestUpdate>(
            endpoint: endpoint,
            identity: desktop,
            peer: mobile.publicKey,
            scope: "session-1"
        )
        let receiverRelay = EncryptedAgentMessageRelay<TestUpdate>(
            endpoint: endpoint,
            identity: mobile,
            peer: desktop.publicKey,
            scope: "session-1"
        )
        #expect(try senderRelay.streamCapability() == receiverRelay.streamCapability())

        let event = EncryptedAgentMessageRelay<TestUpdate>.Event(
            id: UUID(),
            update: TestUpdate(sessionID: "session-1", text: "Hello from Mac")
        )
        let sealed = try senderRelay.seal(event)
        let opened = try receiverRelay.open(.init(id: event.id, cursor: "c1", envelope: sealed))
        #expect(opened.id == event.id)
        #expect(opened.update == event.update)
        #expect(opened.cursor == "c1")
    }

    @Test("AgentMessageHistory merges overlapping pages and preserves client read state")
    func historyMerging() {
        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()
        let readAt = Date(timeIntervalSince1970: 1_700_000_050)
        var history = AgentMessageHistory<BridgeAgentMessage>(messages: [
            BridgeAgentMessage(id: id2, role: .user, content: "Two", timestamp: Date(timeIntervalSince1970: 20), agentHasRead: true, agentReadAt: readAt),
            BridgeAgentMessage(id: id3, role: .assistant, content: "Three", timestamp: Date(timeIntervalSince1970: 30)),
        ])
        history.apply([
            BridgeAgentMessage(id: id1, role: .user, content: "One", timestamp: Date(timeIntervalSince1970: 10)),
            BridgeAgentMessage(id: id2, role: .user, content: "Two", timestamp: Date(timeIntervalSince1970: 20), agentHasRead: false),
        ], hasMore: false)

        #expect(history.messages.map(\.id) == [id1, id2, id3])
        #expect(history.messages[1].agentHasRead == true)
        #expect(history.messages[1].agentReadAt == readAt)
    }

    @Test("AgentRelayDeliveryQueue collapses adjacent updates and inserts gap on overflow")
    @MainActor
    func deliveryQueueCoalescing() {
        struct Delta: Sendable, Equatable {
            let msgID: UUID?
            let text: String
        }
        let queue = AgentRelayDeliveryQueue<Delta>(
            maximumPendingCount: 2,
            collapse: { prev, next in
                guard let a = prev.update.msgID, a == next.update.msgID else { return nil }
                return .init(update: next.update)
            },
            makeGap: { _ in .init(update: Delta(msgID: nil, text: "gap"), requiresSnapshot: true) }
        )
        let sharedID = UUID()
        queue.enqueue(.init(update: Delta(msgID: sharedID, text: "hel")))
        queue.enqueue(.init(update: Delta(msgID: sharedID, text: "hello")))
        #expect(queue.pending.count == 1)
        #expect(queue.pending[0].update.text == "hello")

        queue.enqueue(.init(update: Delta(msgID: UUID(), text: "two")))
        queue.enqueue(.init(update: Delta(msgID: UUID(), text: "three")))
        #expect(queue.pending.count == 2)
        #expect(queue.pending[0].requiresSnapshot == true)
        #expect(queue.pending[1].update.text == "three")
    }

    @Test("AgentMessageOutbox delivers messages in order and tracks conversation session")
    @MainActor
    func outboxDelivery() async throws {
        let agentID = UUID()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        var deliveredTexts: [String] = []
        let outbox = AgentMessageOutbox<String>(
            transport: .init(
                peer: { "peer-a" },
                waitUntilConnected: {},
                recognizesRepeats: { true },
                send: { msg in "session-\(msg.text)" },
                onDelivered: { msg, _ in deliveredTexts.append(msg.text) },
                sessionID: { $0 }
            ),
            store: AgentHistoryCache(root: tempDir)
        )
        outbox.send("first", to: agentID)
        try await Task.sleep(for: .milliseconds(100))
        #expect(deliveredTexts == ["first"])
        #expect(outbox.messages(for: agentID).isEmpty)
        #expect(outbox.conversations[agentID] == "session-first")
    }
}
