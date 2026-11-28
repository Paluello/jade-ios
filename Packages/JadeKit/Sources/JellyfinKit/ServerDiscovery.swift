import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A Jellyfin server found on the local network.
public struct DiscoveredServer: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let address: String
}

/// Looks for Jellyfin on the home network by asking every address of the phone's subnet on port 8096.
/// (Jellyfin's UDP discovery needs a multicast entitlement Apple grants case by case, plain HTTP doesn't.)
public enum ServerDiscovery {
    /// The other addresses of the phone's /24. Bigger networks are cut to the phone's own /24.
    public static func subnetHosts(ip: String, netmask: String) -> [String] {
        func octets(_ s: String) -> [Int]? {
            let parts = s.split(separator: ".").compactMap { Int($0) }
            return parts.count == 4 && parts.allSatisfy({ (0...255).contains($0) }) ? parts : nil
        }
        guard let address = octets(ip), let mask = octets(netmask) else { return [] }
        let network = zip(address, mask).map { $0 & $1 }
        let base = mask[2] == 255 ? network : [address[0], address[1], address[2], 0]
        guard mask[3] == 0 || mask[2] != 255 else {
            // Smaller than /24: scan only what the mask allows.
            let size = 256 - mask[3]
            return (1..<max(size - 1, 1)).map { "\(base[0]).\(base[1]).\(base[2]).\(base[3] + $0)" }.filter { $0 != ip }
        }
        return (1...254).map { "\(base[0]).\(base[1]).\(base[2]).\($0)" }.filter { $0 != ip }
    }

    /// Asks each host for `/System/Info/Public` on port 8096, a few dozen at a time, with a short timeout.
    public static func discover(hosts: [String], identity: ClientIdentity, transport: HTTPTransport,
                                timeout: TimeInterval = 1.5, concurrency: Int = 32) async -> [DiscoveredServer] {
        var found: [DiscoveredServer] = []
        var seen: Set<String> = []
        var index = 0
        while index < hosts.count {
            let batch = hosts[index..<min(index + concurrency, hosts.count)]
            index += concurrency
            let results = await withTaskGroup(of: (Int, DiscoveredServer?).self) { group in
                for (offset, host) in batch.enumerated() {
                    group.addTask {
                        let address = "http://\(host):8096"
                        guard let url = URL(string: address) else { return (offset, nil) }
                        let client = JellyfinClient(baseURL: url, identity: identity, transport: transport)
                        guard let info = try? await client.publicInfo(timeout: timeout) else { return (offset, nil) }
                        return (offset, DiscoveredServer(id: info.id, name: info.serverName, address: address))
                    }
                }
                var collected: [(Int, DiscoveredServer?)] = []
                for await result in group { collected.append(result) }
                return collected.sorted { $0.0 < $1.0 }.compactMap(\.1)
            }
            for server in results where !seen.contains(server.id) {
                seen.insert(server.id)
                found.append(server)
            }
        }
        return found
    }
}
