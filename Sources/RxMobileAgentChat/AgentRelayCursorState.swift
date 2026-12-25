import Foundation

/// Tracks durable relay replay cursors and revision checkpoints for one agent conversation.
public struct AgentRelayCursorState: Codable, Equatable, Sendable {
    public var account: String?
    public var relayURL: URL?
    public var cursor: String?
    public var snapshotRevision: UInt64?
    public var needsSnapshot: Bool
    public var requiredSnapshotRevision: UInt64?
    public var streamingRevision: UInt64?
    public var messageRevisions: [UUID: UInt64]

    public init(
        account: String? = nil,
        relayURL: URL? = nil,
        cursor: String? = nil,
        snapshotRevision: UInt64? = nil,
        needsSnapshot: Bool = false,
        requiredSnapshotRevision: UInt64? = nil,
        streamingRevision: UInt64? = nil,
        messageRevisions: [UUID: UInt64] = [:]
    ) {
        self.account = account
        self.relayURL = relayURL
        self.cursor = cursor
        self.snapshotRevision = snapshotRevision
        self.needsSnapshot = needsSnapshot
        self.requiredSnapshotRevision = requiredSnapshotRevision
        self.streamingRevision = streamingRevision
        self.messageRevisions = messageRevisions
    }

    public var canResume: Bool { cursor != nil && snapshotRevision != nil && !needsSnapshot }

    public mutating func select(account newAccount: String, relayURL newRelayURL: URL) {
        guard account != newAccount || relayURL != newRelayURL else { return }
        let hadScope = account != nil || relayURL != nil
        account = newAccount
        relayURL = newRelayURL
        cursor = nil
        if hadScope {
            snapshotRevision = nil
            requiredSnapshotRevision = nil
            streamingRevision = nil
            needsSnapshot = false
            messageRevisions.removeAll()
        }
    }

    public func accepts(_ revision: UInt64, for id: UUID, replacing: Bool) -> Bool {
        if let previous = messageRevisions[id], revision <= previous { return false }
        if replacing, let snapshotRevision, revision <= snapshotRevision { return false }
        return true
    }

    public mutating func acceptStreamingRevision(_ revision: UInt64) -> Bool {
        guard revision > max(streamingRevision ?? 0, snapshotRevision ?? 0) else { return false }
        streamingRevision = revision
        return true
    }

    public mutating func recordSnapshot(revision: UInt64) {
        snapshotRevision = max(snapshotRevision ?? 0, revision)
        if let required = requiredSnapshotRevision, revision >= required {
            requiredSnapshotRevision = nil
        }
        if requiredSnapshotRevision == nil {
            needsSnapshot = false
        }
    }

    public static func insert<M: BridgeAgentHistoryMessage>(_ message: M, in messages: inout [M]) {
        let index = messages.firstIndex { $0.timestamp > message.timestamp } ?? messages.endIndex
        messages.insert(message, at: index)
    }
}
