import Foundation

/// Desktop-side bounded coalescing delivery queue for durable agent relay events.
/// Adjacent updates for the same message collapse before first send; buffer
/// overflow emits an explicit `requiresSnapshot` gap marker so replaying mobile
/// clients know to fetch a snapshot baseline.
@MainActor
public final class AgentRelayDeliveryQueue<Update: Sendable> {
    public struct Event: Sendable {
        public let id: UUID
        public let update: Update
        public var requiresSnapshot: Bool

        public init(id: UUID = UUID(), update: Update, requiresSnapshot: Bool = false) {
            self.id = id
            self.update = update
            self.requiresSnapshot = requiresSnapshot
        }
    }

    public let maximumPendingCount: Int
    public private(set) var pending: [Event] = []
    public var task: Task<Void, Never>?

    private let collapse: (Event, Event) -> Event?
    private let makeGap: (Update) -> Event

    public init(
        maximumPendingCount: Int = 64,
        collapse: @escaping (Event, Event) -> Event?,
        makeGap: @escaping (Update) -> Event
    ) {
        self.maximumPendingCount = maximumPendingCount
        self.collapse = collapse
        self.makeGap = makeGap
    }

    public func enqueue(_ event: Event) {
        if let previous = pending.last, let merged = collapse(previous, event) {
            pending[pending.count - 1] = merged
        } else if pending.count >= maximumPendingCount, let previous = pending.last {
            pending = [makeGap(previous.update), event]
        } else {
            pending.append(event)
        }
    }

    public func takeNext() -> Event? {
        pending.isEmpty ? nil : pending.removeFirst()
    }

    public func recordFailedEvent(_ event: Event) {
        guard pending.first?.requiresSnapshot != true else { return }
        pending.insert(makeGap(event.update), at: 0)
    }

    public func reset() {
        task?.cancel()
        task = nil
        pending.removeAll()
    }
}
