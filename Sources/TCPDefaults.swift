import Foundation
import Darwin

/// Local interface information only. No DNS lookup, network probes or connection attempts.
struct TCPInterface: Equatable {
    let name: String
    let address: String
    let mask: UInt32

    private static func number(_ text: String) -> UInt32? {
        var value = in_addr()
        guard inet_pton(AF_INET, text, &value) == 1 else { return nil }
        return UInt32(bigEndian: value.s_addr)
    }

    static func preferred(for host: String, in list: [Self]) -> Self? {
        if list.count == 1 { return list.first }
        return subnetMatch(for: host, in: list)
    }

    // Only prefill a missing/stale IP if one interface actually shares the peer's
    // subnet. A sole interface on an unrelated hotspot is not a match.
    static func subnetMatch(for host: String, in list: [Self]) -> Self? {
        guard let target = number(host) else { return nil }
        let matches = list.filter { candidate in
            guard candidate.mask != 0, let own = number(candidate.address) else { return false }
            return target != own && (target & candidate.mask) == (own & candidate.mask)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static func replacement(for ip: String, host: String, in list: [Self]) -> Self? {
        guard !list.contains(where: { $0.address == ip }) else { return nil }
        guard ip.isEmpty || (number(ip) != nil && !ip.hasPrefix("127.") && ip != "0.0.0.0") else { return nil }
        return subnetMatch(for: host, in: list)
    }

    // Test the precise local socket operation without listening or sending a packet.
    private static func bindCode(_ ip: String) -> Int32 {
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = 0
        guard inet_pton(AF_INET, ip, &local.sin_addr) == 1 else { return EINVAL }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return errno }
        defer { _ = Darwin.close(fd) }
        return withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 ? 0 : errno
            }
        }
    }

    static func bindMessage(_ ip: String) -> String {
        "macOS couldn’t bind \(ip). Use Test IP under This Mac, then retry."
    }

    static func addressLost(_ line: String) -> Bool {
        line.contains("[Errno \(EADDRNOTAVAIL)]")
    }

    static func problem(_ ip: String, in list: [Self] = TCPInterface.available(),
                        probe: ((String) -> Int32)? = nil) -> String? {
        guard !list.isEmpty else { return "No active Mac IPv4. Join the device’s network, then click Auto-fill." }
        guard !ip.isEmpty else { return "Click Auto-fill to choose this Mac’s IPv4 address." }
        guard list.contains(where: { $0.address == ip }) else {
            return "This Mac doesn’t have \(ip). Click Auto-fill to refresh its address."
        }
        let code = (probe ?? bindCode)(ip)
        if code == 0 { return nil }
        if code == EADDRNOTAVAIL { return bindMessage(ip) }
        return "Can’t bind \(ip): \(String(cString: strerror(code))) (\(code))."
    }

    static func available() -> [Self] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let head = first else { return [] }
        defer { freeifaddrs(head) }
        var result: [Self] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        func value(_ address: UnsafeMutablePointer<sockaddr>) -> UInt32 {
            address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
        }
        while let current = cursor {
            let info = current.pointee
            cursor = info.ifa_next
            guard info.ifa_flags & UInt32(IFF_UP) != 0, info.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  let addr = info.ifa_addr, addr.pointee.sa_family == sa_family_t(AF_INET),
                  let mask = info.ifa_netmask else { continue }
            let ip = value(addr)
            guard ip >> 24 != 0, ip >> 24 != 127, ip >> 24 < 224 else { continue }
            let address = [24, 16, 8, 0].map { String((ip >> $0) & 255) }.joined(separator: ".")
            if !result.contains(where: { $0.address == address }) {
                result.append(Self(name: String(cString: info.ifa_name), address: address, mask: value(mask)))
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct TCPBookmark {
    let label: String
    let host: String
    let port: String
    var display: String { (host.contains(":") ? "[\(host)]" : host) + ":" + port }
    static func choices(saved: String, previous: [String: Any]) -> [Self] {
        var result: [Self] = []
        func add(_ label: String, _ host: String, _ port: String) {
            let h = clean(host), p = clean(port)
            guard rawCommand(h, p) != nil,
                  !result.contains(where: { $0.host == h && $0.port == p }) else { return }
            result.append(Self(label: label, host: h, port: p))
        }
        func parse(_ profiles: String, label: String) {
            for raw in profiles.split(separator: "\n") {
                let parts = raw.split(separator: "|", omittingEmptySubsequences: false)
                if parts.count == 4 && parts[0] == "TCP" {
                    add(label, String(parts[1]), String(parts[2]))
                }
            }
        }
        parse(saved, label: "Saved device")
        if let host = previous["plainHost"] as? String {
            add("Previous app", host, previous["plainPort"] as? String ?? "2222")
        }
        parse(previous["savedProfiles"] as? String ?? "", label: "Previous app")
        return result
    }
}
