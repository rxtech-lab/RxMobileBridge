import Foundation

/// Protocol for messages stored in `AgentMessageHistory` and merged with live relay updates.
public protocol BridgeAgentHistoryMessage: Codable, Sendable, Identifiable where ID == UUID {
    var timestamp: Date { get }
    var isResponseComplete: Bool { get }
    mutating func mergePreservedClientState(from cached: Self)
}

extension BridgeAgentMessage: BridgeAgentHistoryMessage {
    public mutating func mergePreservedClientState(from cached: BridgeAgentMessage) {
        if !isResponseComplete && cached.isResponseComplete {
            self = cached
            return
        }
        deletedBubbleIndices.formUnion(cached.deletedBubbleIndices)
        if cached.agentHasRead {
            agentHasRead = true
            agentReadAt = cached.agentReadAt ?? agentReadAt
        }
    }
}

/// Gap-aware paginated transcript history that can merge fresh snapshots,
/// older pages, and live relay updates without losing messages.
public struct AgentMessageHistory<Message: BridgeAgentHistoryMessage>: Codable, Sendable {
    public var messages: [Message] = []
    public var nextPageBefore: UUID?
    public var relay: AgentRelayCursorState?

    public init(messages: [Message] = [], nextPageBefore: UUID? = nil, relay: AgentRelayCursorState? = nil) {
        self.messages = messages
        self.nextPageBefore = nextPageBefore
        self.relay = relay
    }

    public mutating func apply(_ page: [Message], hasMore: Bool, before anchor: UUID? = nil) {
        let end: Int
        if let anchor {
            guard nextPageBefore == anchor, let index = messages.firstIndex(where: { $0.id == anchor }) else { return }
            end = index
        } else {
            end = messages.endIndex
        }
        guard let first = page.first, let last = page.last else {
            if anchor != nil || messages.isEmpty { nextPageBefore = nil }
            return
        }
        let previous = messages[..<end]
        let ids = Set(page.map(\.id))
        let overlap = previous.firstIndex { ids.contains($0.id) }
        let prefix = hasMore ? previous[..<(overlap ?? end)] : previous[..<0]
        let liveSuffix = anchor == nil
            ? previous.lastIndex(where: { $0.id == last.id }).map { previous[previous.index(after: $0)...] }
            : nil
        if !hasMore {
            nextPageBefore = nil
        } else if overlap.map({ previous[$0].id }) != first.id
                    || (nextPageBefore != nil && !prefix.contains { $0.id == nextPageBefore }) {
            nextPageBefore = first.id
        }
        let cachedByID = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let refreshed = page.map { incoming -> Message in
            guard let cached = cachedByID[incoming.id] else { return incoming }
            var merged = incoming
            merged.mergePreservedClientState(from: cached)
            return merged
        }
        let suffix = liveSuffix ?? messages[end...]
        messages = prefix + refreshed + suffix.filter { !ids.contains($0.id) }
    }
}
