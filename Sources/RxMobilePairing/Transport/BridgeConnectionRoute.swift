import Foundation

/// How a mobile device currently reaches its paired desktop computer.
public enum BridgeConnectionRoute: Equatable, Sendable {
    /// Peer-to-peer over the local network.
    case lan(rttMillis: Int?)
    /// Peer-to-peer over the internet through a mapped router port.
    case directInternet(rttMillis: Int?)
    /// Through the relay server.
    case relay(host: String?)
    case connecting
    case offline

    public var title: String {
        switch self {
        case .lan: String(localized: "LAN")
        case .directInternet: String(localized: "Direct")
        case .relay: String(localized: "Relay")
        case .connecting: String(localized: "Connecting")
        case .offline: String(localized: "Offline")
        }
    }

    public var detail: String {
        switch self {
        case .lan(let rtt):
            Self.withRTT(String(localized: "Connected directly over your local network."), rtt)
        case .directInternet(let rtt):
            Self.withRTT(String(localized: "Connected directly over the internet."), rtt)
        case .relay(let host):
            if let host {
                String(localized: "Connected through the relay server \(host). Messages stay end-to-end encrypted.")
            } else {
                String(localized: "Connected through the relay server. Messages stay end-to-end encrypted.")
            }
        case .connecting:
            String(localized: "Connecting to your Mac…")
        case .offline:
            String(localized: "Not connected to your Mac.")
        }
    }

    public var systemImage: String {
        switch self {
        case .lan: "wifi"
        case .directInternet: "point.3.connected.trianglepath.dotted"
        case .relay: "cloud"
        case .connecting: "arrow.triangle.2.circlepath"
        case .offline: "wifi.slash"
        }
    }

    public static func resolve(
        path: ConnectionPathKind,
        rttMillis: Int?,
        connectionState: TransportConnectionState,
        relayHost: String?,
        suspendedForBackground: Bool = false
    ) -> BridgeConnectionRoute {
        switch path {
        case .directLAN: return .lan(rttMillis: rttMillis)
        case .directWAN: return .directInternet(rttMillis: rttMillis)
        case .relay: break
        }
        switch connectionState {
        case .connected: return .relay(host: relayHost)
        case .connecting, .reconnecting: return .connecting
        case .disconnected: return suspendedForBackground ? .connecting : .offline
        }
    }

    private static func withRTT(_ text: String, _ rtt: Int?) -> String {
        guard let rtt else { return text }
        return text + " " + String(localized: "Round trip \(rtt) ms.")
    }
}
