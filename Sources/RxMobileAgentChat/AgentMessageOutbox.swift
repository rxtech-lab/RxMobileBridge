import Foundation
import Observation

/// Durable, ordered outgoing text message outbox for mobile-to-desktop agent chats.
///
/// Messages are saved immediately, sent one at a time per agent, retried on
/// transient disconnect, and marked failed/unconfirmed when delivery cannot be
/// verified.
@MainActor @Observable
public final class AgentMessageOutbox<DeliveryResult: Sendable> {
    public struct Message: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID
        public let peer: String
        public let agentID: UUID
        public let text: String
        public var sentAt: Date
        public var failure: String?
        public var isUnconfirmed: Bool
        public var referencedProjectIDs: [UUID]?
        public var referencedCloudProjectIDs: [String]?

        public init(
            id: UUID = UUID(),
            peer: String,
            agentID: UUID,
            text: String,
            sentAt: Date = Date(),
            failure: String? = nil,
            isUnconfirmed: Bool = false,
            referencedProjectIDs: [UUID]? = nil,
            referencedCloudProjectIDs: [String]? = nil
        ) {
            self.id = id
            self.peer = peer
            self.agentID = agentID
            self.text = text
            self.sentAt = sentAt
            self.failure = failure
            self.isUnconfirmed = isUnconfirmed
            self.referencedProjectIDs = referencedProjectIDs
            self.referencedCloudProjectIDs = referencedCloudProjectIDs
        }
    }

    public struct Transport {
        public var peer: @MainActor () -> String
        public var waitUntilConnected: @MainActor () async -> Void
        public var recognizesRepeats: @MainActor () -> Bool?
        public var send: @MainActor (Message) async throws -> DeliveryResult
        public var onDelivered: @MainActor (Message, DeliveryResult) -> Void
        public var onFailed: @MainActor () -> Void
        public var sessionID: @MainActor (DeliveryResult) -> String?
        public var retryDelay: Duration

        public init(
            peer: @escaping @MainActor () -> String,
            waitUntilConnected: @escaping @MainActor () async -> Void,
            recognizesRepeats: @escaping @MainActor () -> Bool?,
            send: @escaping @MainActor (Message) async throws -> DeliveryResult,
            onDelivered: @escaping @MainActor (Message, DeliveryResult) -> Void,
            onFailed: @escaping @MainActor () -> Void = {},
            sessionID: @escaping @MainActor (DeliveryResult) -> String? = { _ in nil },
            retryDelay: Duration = .seconds(2)
        ) {
            self.peer = peer
            self.waitUntilConnected = waitUntilConnected
            self.recognizesRepeats = recognizesRepeats
            self.send = send
            self.onDelivered = onDelivered
            self.onFailed = onFailed
            self.sessionID = sessionID
            self.retryDelay = retryDelay
        }
    }

    public private(set) var messages: [Message] = []
    public private(set) var conversations: [UUID: String] = [:]

    @ObservationIgnored private let transport: Transport
    @ObservationIgnored private let store: AgentHistoryCache
    @ObservationIgnored private var workers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var restoredPeers: Set<String> = []

    public static var defaultStore: AgentHistoryCache {
        AgentHistoryCache(
            root: URL.applicationSupportDirectory.appendingPathComponent("AgentOutbox", isDirectory: true)
        )
    }

    public init(transport: Transport, store: AgentHistoryCache = AgentMessageOutbox.defaultStore) {
        self.transport = transport
        self.store = store
    }

    public func messages(for agentID: UUID) -> [Message] {
        let peer = transport.peer()
        return messages.filter { $0.agentID == agentID && $0.peer == peer }
    }

    public func send(
        _ text: String,
        to agentID: UUID,
        referencedProjectIDs: [UUID] = [],
        referencedCloudProjectIDs: [String] = []
    ) {
        let peer = transport.peer()
        guard !peer.isEmpty else { return }
        messages.append(Message(
            peer: peer,
            agentID: agentID,
            text: text,
            referencedProjectIDs: referencedProjectIDs.isEmpty ? nil : referencedProjectIDs,
            referencedCloudProjectIDs: referencedCloudProjectIDs.isEmpty ? nil : referencedCloudProjectIDs
        ))
        save(peer)
        deliver(agentID)
    }

    public func retry(_ id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id && $0.failure != nil }) else { return }
        var message = messages.remove(at: index)
        message.failure = nil
        message.isUnconfirmed = false
        message.sentAt = .now
        messages.append(message)
        save(message.peer)
        deliver(message.agentID)
    }

    public func remove(_ id: UUID) {
        guard let message = messages.first(where: { $0.id == id }) else { return }
        messages.removeAll { $0.id == id }
        save(message.peer)
    }

    public func removeAll(for agentID: UUID) {
        let peer = transport.peer()
        workers.removeValue(forKey: agentID)?.cancel()
        conversations.removeValue(forKey: agentID)
        messages.removeAll { $0.agentID == agentID && $0.peer == peer }
        save(peer)
    }

    public func restore(peer: String) async {
        guard !peer.isEmpty, restoredPeers.insert(peer).inserted else { return }
        let saved: [Message] = await store.load([Message].self, peer: peer, session: "outbox") ?? []
        let existingIDs = Set(messages.map(\.id))
        let fresh = saved.filter { $0.peer == peer && !existingIDs.contains($0.id) }
        guard !fresh.isEmpty else { return }
        messages.insert(contentsOf: fresh, at: 0)
        for agentID in Set(fresh.map(\.agentID)) {
            deliver(agentID)
        }
    }

    public func resumeAll() {
        let peer = transport.peer()
        for agentID in Set(messages.filter { $0.peer == peer && $0.failure == nil }.map(\.agentID)) {
            deliver(agentID)
        }
    }

    public func clearPeer(_ peer: String) {
        for (id, task) in workers { task.cancel(); workers.removeValue(forKey: id) }
        messages.removeAll { $0.peer == peer }
        restoredPeers.remove(peer)
        store.removeAll(peer: peer)
    }

    private func deliver(_ agentID: UUID) {
        guard workers[agentID] == nil else { return }
        workers[agentID] = Task { [weak self] in
            defer { self?.workers.removeValue(forKey: agentID) }
            await self?.drain(agentID)
        }
    }

    private func drain(_ agentID: UUID) async {
        while !Task.isCancelled {
            let peer = transport.peer()
            guard let index = messages.firstIndex(where: { $0.agentID == agentID && $0.peer == peer && $0.failure == nil }) else {
                return
            }
            let message = messages[index]
            if message.isUnconfirmed && transport.recognizesRepeats() != true {
                markFailed(message.id, reason: String(localized: "Delivery could not be confirmed. Tap to try again."))
                continue
            }
            await transport.waitUntilConnected()
            guard !Task.isCancelled, transport.peer() == peer else { return }
            guard let currentIndex = messages.firstIndex(where: { $0.id == message.id }) else { continue }
            messages[currentIndex].isUnconfirmed = true
            save(peer)
            do {
                let result = try await transport.send(message)
                guard !Task.isCancelled else { return }
                messages.removeAll { $0.id == message.id }
                if let session = transport.sessionID(result) {
                    conversations[agentID] = session
                }
                save(peer)
                transport.onDelivered(message, result)
            } catch {
                guard !Task.isCancelled else { return }
                if transport.recognizesRepeats() == true {
                    try? await Task.sleep(for: transport.retryDelay)
                    continue
                }
                markFailed(message.id, reason: error.localizedDescription)
            }
        }
    }

    private func markFailed(_ id: UUID, reason: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].failure = reason
        save(messages[index].peer)
        transport.onFailed()
    }

    private func save(_ peer: String) {
        guard !peer.isEmpty else { return }
        let items = messages.filter { $0.peer == peer }
        store.save(items, peer: peer, session: "outbox")
    }
}
