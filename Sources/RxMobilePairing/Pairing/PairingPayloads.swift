import Foundation

public struct PairRequestPayload: Codable, Sendable, Equatable {
    public let mobilePubkeyHex: String
    public let displayName: String
    public let platform: String
    public let appVersion: String
    public let apnsEnvironment: String?

    public init(
        mobilePubkeyHex: String,
        displayName: String,
        platform: String,
        appVersion: String,
        apnsEnvironment: String? = nil
    ) {
        self.mobilePubkeyHex = mobilePubkeyHex
        self.displayName = displayName
        self.platform = platform
        self.appVersion = appVersion
        self.apnsEnvironment = apnsEnvironment
    }
}

public struct PairAckPayload: Codable, Sendable, Equatable {
    public let accepted: Bool
    public let desktopName: String
    public let reason: String?

    public init(accepted: Bool, desktopName: String, reason: String? = nil) {
        self.accepted = accepted
        self.desktopName = desktopName
        self.reason = reason
    }
}

public struct UnpairPayload: Codable, Sendable, Equatable {
    public let reason: String?

    public init(reason: String? = nil) {
        self.reason = reason
    }
}

public struct APNsTokenPayload: Codable, Sendable, Equatable {
    public let tokenHex: String
    public let environment: String

    public init(tokenHex: String, environment: String) {
        self.tokenHex = tokenHex
        self.environment = environment
    }
}

public struct PushTokenPayload: Codable, Sendable, Equatable {
    public let provider: String
    public let token: String
    public let environment: String?

    public init(provider: String, token: String, environment: String? = nil) {
        self.provider = provider
        self.token = token
        self.environment = environment
    }
}

public struct PingPayload: Codable, Sendable, Equatable {
    public let sentAt: Date

    public init(sentAt: Date = .now) {
        self.sentAt = sentAt
    }
}

public struct PongPayload: Codable, Sendable, Equatable {
    public let echoedAt: Date

    public init(echoedAt: Date) {
        self.echoedAt = echoedAt
    }
}
