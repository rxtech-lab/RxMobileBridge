import Foundation

/// Role of a message inside a mobile-to-desktop agent conversation.
public enum BridgeMessageRole: String, Codable, Sendable, Equatable {
    case user
    case assistant
    case system
}

/// File or image attachment referenced by an agent chat message.
public struct BridgeAgentAttachment: Codable, Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let kind: Kind
    public let width: Int?
    public let height: Int?

    public enum Kind: String, Codable, Sendable, Equatable {
        case image
        case file
    }

    public init(name: String, path: String, kind: Kind = .file, width: Int? = nil, height: Int? = nil) {
        self.name = name
        self.path = path
        self.kind = kind
        self.width = width
        self.height = height
    }
}

/// A standalone agent conversation message model for apps adopting `RxMobileAgentChat`.
public struct BridgeAgentMessage: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let role: BridgeMessageRole
    public var content: String
    public var timestamp: Date
    public var attachments: [BridgeAgentAttachment]
    public var replyQuote: String?
    public var isStreaming: Bool
    public var isResponseComplete: Bool
    public var agentHasRead: Bool
    public var agentReadAt: Date?
    public var deletedBubbleIndices: Set<Int>

    public init(
        id: UUID = UUID(),
        role: BridgeMessageRole,
        content: String,
        timestamp: Date = .now,
        attachments: [BridgeAgentAttachment] = [],
        replyQuote: String? = nil,
        isStreaming: Bool = false,
        isResponseComplete: Bool = true,
        agentHasRead: Bool = false,
        agentReadAt: Date? = nil,
        deletedBubbleIndices: Set<Int> = []
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.attachments = attachments
        self.replyQuote = replyQuote
        self.isStreaming = isStreaming
        self.isResponseComplete = isResponseComplete
        self.agentHasRead = agentHasRead
        self.agentReadAt = agentReadAt
        self.deletedBubbleIndices = deletedBubbleIndices
    }
}

/// Summary of a desktop agent shown in mobile agent chat headers and empty states.
public struct BridgeAgentSummary: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var displayName: String
    public var roleSummary: String
    public var modelLabel: String
    public var symbol: String
    public var colorHex: String
    public var avatarPNG: Data?
    public var primarySessionID: String?
    public var isStreaming: Bool
    public var hasUnread: Bool

    public init(
        id: UUID,
        displayName: String,
        roleSummary: String = "",
        modelLabel: String = "",
        symbol: String = "sparkles",
        colorHex: String = "#0A7CFF",
        avatarPNG: Data? = nil,
        primarySessionID: String? = nil,
        isStreaming: Bool = false,
        hasUnread: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.roleSummary = roleSummary
        self.modelLabel = modelLabel
        self.symbol = symbol
        self.colorHex = colorHex
        self.avatarPNG = avatarPNG
        self.primarySessionID = primarySessionID
        self.isStreaming = isStreaming
        self.hasUnread = hasUnread
    }
}

/// Lifecycle phase of an outgoing mobile-to-desktop message or attachment.
public enum BridgeOutgoingSendPhase: Equatable, Sendable {
    case uploading
    case sending
    case delivered
    case failed(String)
}
