import Foundation

/// Protocol adopted by any encrypted wire payload carried over `BridgeTransport`
/// and `BridgeSyncClient`. Apps with their own domain payloads conform once to
/// reuse the full E2E relay + direct LAN/WAN transport stack.
public protocol BridgePayload: Codable, Sendable {
    var logName: String { get }
    var iceCandidatesPayload: ICECandidatesPayload? { get }
    var iceSelectedPayload: ICESelectedPayload? { get }
    static func iceCandidates(_ payload: ICECandidatesPayload) -> Self
    static func iceSelected(_ payload: ICESelectedPayload) -> Self
}

public extension BridgePayload {
    var isICESignaling: Bool {
        iceCandidatesPayload != nil || iceSelectedPayload != nil
    }
}

/// Minimal standalone payload for apps adopting `RxMobileBridge` without a
/// custom envelope enum. Wire-compatible with RxCode's tagged JSON format.
public enum DefaultBridgePayload: BridgePayload, Equatable {
    case pairRequest(PairRequestPayload)
    case pairAck(PairAckPayload)
    case unpair(UnpairPayload)
    case ping(PingPayload)
    case pong(PongPayload)
    case iceCandidates(ICECandidatesPayload)
    case iceSelected(ICESelectedPayload)
    case custom(type: String, data: Data)
    case unknown(type: String)

    public var logName: String {
        switch self {
        case .pairRequest: return "pair_request"
        case .pairAck: return "pair_ack"
        case .unpair: return "unpair"
        case .ping: return "ping"
        case .pong: return "pong"
        case .iceCandidates: return "ice_candidates"
        case .iceSelected: return "ice_selected"
        case .custom(let type, _): return type
        case .unknown(let type): return type
        }
    }

    public var iceCandidatesPayload: ICECandidatesPayload? {
        if case .iceCandidates(let value) = self { return value }
        return nil
    }

    public var iceSelectedPayload: ICESelectedPayload? {
        if case .iceSelected(let value) = self { return value }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case type, data
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "pair_request":
            self = .pairRequest(try container.decode(PairRequestPayload.self, forKey: .data))
        case "pair_ack":
            self = .pairAck(try container.decode(PairAckPayload.self, forKey: .data))
        case "unpair":
            self = .unpair(try container.decode(UnpairPayload.self, forKey: .data))
        case "ping":
            self = .ping(try container.decode(PingPayload.self, forKey: .data))
        case "pong":
            self = .pong(try container.decode(PongPayload.self, forKey: .data))
        case "ice_candidates":
            self = .iceCandidates(try container.decode(ICECandidatesPayload.self, forKey: .data))
        case "ice_selected":
            self = .iceSelected(try container.decode(ICESelectedPayload.self, forKey: .data))
        default:
            if let data = try? container.decode(Data.self, forKey: .data) {
                self = .custom(type: type, data: data)
            } else {
                self = .unknown(type: type)
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(logName, forKey: .type)
        switch self {
        case .pairRequest(let p): try container.encode(p, forKey: .data)
        case .pairAck(let p): try container.encode(p, forKey: .data)
        case .unpair(let p): try container.encode(p, forKey: .data)
        case .ping(let p): try container.encode(p, forKey: .data)
        case .pong(let p): try container.encode(p, forKey: .data)
        case .iceCandidates(let p): try container.encode(p, forKey: .data)
        case .iceSelected(let p): try container.encode(p, forKey: .data)
        case .custom(_, let data): try container.encode(data, forKey: .data)
        case .unknown: break
        }
    }
}
