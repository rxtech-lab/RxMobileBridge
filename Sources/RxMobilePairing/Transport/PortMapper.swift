import Foundation
import Network
import os
#if canImport(Darwin)
import Darwin
#endif

/// A best-effort NAT-PMP (RFC 6886) client used to obtain a reachable public
/// IP:port for WAN-direct candidates.
public struct PortMapping: Sendable, Equatable {
    public let publicIP: String
    public let externalPort: UInt16
    public let lifetimeSeconds: UInt32

    public init(publicIP: String, externalPort: UInt16, lifetimeSeconds: UInt32) {
        self.publicIP = publicIP
        self.externalPort = externalPort
        self.lifetimeSeconds = lifetimeSeconds
    }
}

public actor PortMapper {
    private static let natpmpPort: UInt16 = 5351
    private let logger = Logger(subsystem: "app.rxlab.RxMobileBridge", category: "PortMapper")

    public init() {}

    public func requestMapping(internalPort: UInt16, lifetime: UInt32 = 3600) async -> PortMapping? {
        guard !Task.isCancelled else { return nil }
        guard let gateway = Self.defaultGatewayIPv4() else {
            logger.info("[PortMapper] no default gateway found — WAN-direct unavailable")
            return nil
        }
        guard let publicIP = await sendExternalAddressRequest(gateway: gateway) else {
            guard !Task.isCancelled else { return nil }
            logger.info("[PortMapper] gateway \(gateway, privacy: .public) did not answer NAT-PMP — WAN-direct unavailable")
            return nil
        }
        guard !Task.isCancelled else { return nil }
        guard let external = await sendMapRequest(gateway: gateway, internalPort: internalPort, lifetime: lifetime) else {
            return nil
        }
        guard !Task.isCancelled else { return nil }
        logger.info("[PortMapper] mapped \(internalPort, privacy: .public) -> \(publicIP, privacy: .public):\(external.port, privacy: .public) lifetime=\(external.lifetime, privacy: .public)s")
        return PortMapping(publicIP: publicIP, externalPort: external.port, lifetimeSeconds: external.lifetime)
    }

    private func sendExternalAddressRequest(gateway: String) async -> String? {
        let request = Data([0, 0])
        guard let response = await exchange(gateway: gateway, request: request, minResponse: 12) else { return nil }
        guard response.count >= 12, response[1] == 128 else { return nil }
        let result = UInt16(response[2]) << 8 | UInt16(response[3])
        guard result == 0 else { return nil }
        return "\(response[8]).\(response[9]).\(response[10]).\(response[11])"
    }

    private func sendMapRequest(gateway: String, internalPort: UInt16, lifetime: UInt32) async -> (port: UInt16, lifetime: UInt32)? {
        var request = Data()
        request.append(0)
        request.append(2)
        request.append(contentsOf: [0, 0])
        request.append(UInt8(internalPort >> 8)); request.append(UInt8(internalPort & 0xff))
        request.append(UInt8(internalPort >> 8)); request.append(UInt8(internalPort & 0xff))
        request.append(UInt8((lifetime >> 24) & 0xff)); request.append(UInt8((lifetime >> 16) & 0xff))
        request.append(UInt8((lifetime >> 8) & 0xff)); request.append(UInt8(lifetime & 0xff))

        guard let response = await exchange(gateway: gateway, request: request, minResponse: 16) else { return nil }
        guard response.count >= 16, response[1] == 130 else { return nil }
        let result = UInt16(response[2]) << 8 | UInt16(response[3])
        guard result == 0 else { return nil }
        let externalPort = UInt16(response[10]) << 8 | UInt16(response[11])
        let grantedLifetime = UInt32(response[12]) << 24 | UInt32(response[13]) << 16 | UInt32(response[14]) << 8 | UInt32(response[15])
        return (externalPort, grantedLifetime)
    }

    private func exchange(gateway: String, request: Data, minResponse: Int) async -> Data? {
        guard let port = NWEndpoint.Port(rawValue: Self.natpmpPort) else { return nil }
        let host = NWEndpoint.Host(gateway)
        let connection = NWConnection(host: host, port: port, using: .udp)
        let queue = DispatchQueue(label: "app.rxlab.RxMobileBridge.portmapper")

        return await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            let state = ExchangeState()
            connection.stateUpdateHandler = { st in
                if case .ready = st {
                    connection.send(content: request, completion: .contentProcessed { _ in })
                    connection.receiveMessage { data, _, _, _ in
                        state.finish(cont: cont, connection: connection, value: (data?.count ?? 0) >= minResponse ? data : nil)
                    }
                } else if case .failed = st {
                    state.finish(cont: cont, connection: connection, value: nil)
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 2.0) {
                state.finish(cont: cont, connection: connection, value: nil)
            }
        }
    }

    private final class ExchangeState: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func finish(cont: CheckedContinuation<Data?, Never>, connection: NWConnection, value: Data?) {
            lock.lock()
            if done { lock.unlock(); return }
            done = true
            lock.unlock()
            connection.cancel()
            cont.resume(returning: value)
        }
    }

#if os(macOS)
    static func defaultGatewayIPv4() -> String? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_DUMP, 0]
        var len = 0
        guard sysctl(&mib, u_int(mib.count), nil, &len, nil, 0) == 0, len > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, u_int(mib.count), &buffer, &len, nil, 0) == 0 else { return nil }

        return buffer.withUnsafeBytes { raw -> String? in
            var offset = 0
            let base = raw.baseAddress!
            while offset < len {
                let hdr = base.advanced(by: offset).assumingMemoryBound(to: rt_msghdr.self).pointee
                if hdr.rtm_msglen == 0 { break }
                if (hdr.rtm_flags & RTF_GATEWAY) != 0 {
                    if let gw = gatewayAddress(base: base, msgOffset: offset, addrsMask: hdr.rtm_addrs, msgLen: Int(hdr.rtm_msglen)) {
                        return gw
                    }
                }
                offset += Int(hdr.rtm_msglen)
            }
            return nil
        }
    }

    private static func gatewayAddress(base: UnsafeRawPointer, msgOffset: Int, addrsMask: Int32, msgLen: Int) -> String? {
        var cursor = msgOffset + MemoryLayout<rt_msghdr>.stride
        let end = msgOffset + msgLen
        var isDefaultDestination = false
        var gateway: String?

        let order: [Int32] = [RTA_DST, RTA_GATEWAY, RTA_NETMASK, RTA_GENMASK, RTA_IFP, RTA_IFA, RTA_AUTHOR, RTA_BRD]
        for bit in order {
            guard (addrsMask & bit) != 0, cursor + MemoryLayout<sockaddr>.size <= end else { continue }
            let sa = base.advanced(by: cursor).assumingMemoryBound(to: sockaddr.self)
            let saLen = Int(sa.pointee.sa_len)
            let advance = saLen == 0 ? 4 : (saLen + 3) & ~3

            if sa.pointee.sa_family == UInt8(AF_INET) {
                let sin = base.advanced(by: cursor).assumingMemoryBound(to: sockaddr_in.self).pointee
                let ip = ipv4String(sin.sin_addr)
                if bit == RTA_DST {
                    isDefaultDestination = (sin.sin_addr.s_addr == 0)
                } else if bit == RTA_GATEWAY {
                    gateway = ip
                }
            }
            cursor += advance
        }
        return isDefaultDestination ? gateway : nil
    }

    private static func ipv4String(_ addr: in_addr) -> String {
        let n = addr.s_addr
        return "\(n & 0xff).\((n >> 8) & 0xff).\((n >> 16) & 0xff).\((n >> 24) & 0xff)"
    }
#else
    static func defaultGatewayIPv4() -> String? { nil }
#endif
}
