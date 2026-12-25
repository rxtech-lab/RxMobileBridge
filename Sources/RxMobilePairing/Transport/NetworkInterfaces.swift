import Foundation
import Network
#if canImport(Darwin)
import Darwin
#endif

/// Enumerates this device's usable local IP addresses for raw-interface ICE
/// candidates — the fallback for subnets where mDNS/Bonjour is blocked.
public enum NetworkInterfaces {
    /// Non-loopback, non-link-local IPv4/IPv6 literals for up interfaces.
    public static func localIPAddresses() -> [String] {
        var addresses: [String] = []
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(ifaddrPtr) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cursor {
            defer { cursor = ptr.pointee.ifa_next }
            let flags = Int32(ptr.pointee.ifa_flags)
            guard (flags & Int32(IFF_UP)) != 0,
                  (flags & Int32(IFF_LOOPBACK)) == 0,
                  let addr = ptr.pointee.ifa_addr else { continue }
            let family = addr.pointee.sa_family
            guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr, socklen_t(addr.pointee.sa_len),
                &host, socklen_t(host.count),
                nil, 0, NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let bytes = host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            var ip = String(decoding: bytes, as: UTF8.self)
            if let pct = ip.firstIndex(of: "%") { ip = String(ip[..<pct]) }
            guard isRoutable(ip) else { continue }
            if !addresses.contains(ip) { addresses.append(ip) }
        }
        return addresses
    }

    private static func isRoutable(_ ip: String) -> Bool {
        if ip == "127.0.0.1" || ip == "::1" { return false }
        if ip.hasPrefix("169.254.") { return false }
        let lower = ip.lowercased()
        if lower.hasPrefix("fe80:") { return false }
        return true
    }
}
