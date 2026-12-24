import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
import JellyfinKit

/// Whether an address leads to the Jade-Server this phone is paired with. Asked before sending any access
/// there: on someone else's Wi-Fi another device may have the same address as the server at home.
public enum ServerIdentity: Equatable, Sendable {
    /// It knows the secret of the pairing.
    case proven
    /// A Jade-Server older than 1.8.4, which can't prove it.
    case unproven
    /// Something else, or another Jade-Server.
    case other
    case unreachable
}

private struct IdentityReply: Decodable { let proof: String }

extension JadeServerClient {
    /// What the server must answer to `nonce`: both sides know `key` (the bridge token), nobody else does.
    static func proof(nonce: String, key: String) -> String? {
        #if canImport(CryptoKit)
        let code = HMAC<SHA256>.authenticationCode(for: Data("jade-identity:\(nonce)".utf8), using: SymmetricKey(data: Data(key.utf8)))
        return code.map { String(format: "%02x", $0) }.joined()
        #else
        return nil
        #endif
    }

    private func challenge() throws -> (nonce: String, request: URLRequest) {
        let nonce = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        return (nonce, try request("GET", "identity", query: [URLQueryItem(name: "nonce", value: nonce)]))
    }

    /// Whether anything answers, without waiting for the services behind the server (as `health` does).
    public func isAnswering() async -> Bool {
        guard let request = try? challenge().request else { return false }
        return (try? await transport.send(request)) != nil
    }

    /// Asks the server to prove it is the one paired with this phone. Use it on a client without a token.
    public func identity(key: String) async -> ServerIdentity {
        guard let (nonce, request) = try? challenge(), let expected = Self.proof(nonce: nonce, key: key) else { return .other }
        guard let (data, response) = try? await transport.send(request) else { return .unreachable }
        if response.statusCode == 200 {
            return (try? JSONDecoder().decode(IdentityReply.self, from: data))?.proof == expected ? .proven : .other
        }
        return (try? await health()) != nil ? .unproven : .other
    }

    /// Where Jade-Server may answer directly: the address saved at home, then the machine Jellyfin is on
    /// (which with a VPN also has an address that works away from home).
    public static func directCandidates(saved: URL, jellyfin: URL?) -> [URL] {
        // "….iroh" stands for an address nobody knows (paired with the QR).
        let known = saved.host()?.hasSuffix(".iroh") == true ? [] : [saved]
        let near = jellyfin.map { guesses(nearJellyfin: $0) } ?? []
        return known + near.filter { !known.contains($0) }
    }

    /// Asks all the addresses at once. `proven` is returned as soon as one proves to be the paired server;
    /// otherwise, once all have answered, an older Jade-Server that can't prove it.
    public static func findDirect(among urls: [URL], key: String, transport: HTTPTransport,
                                  timeout: TimeInterval = 3) async -> (url: URL, proven: Bool)? {
        await withTaskGroup(of: (Int, ServerIdentity).self) { group in
            for (index, url) in urls.enumerated() {
                group.addTask {
                    (index, await JadeServerClient(baseURL: url, transport: transport, timeout: timeout).identity(key: key))
                }
            }
            var older: Int?
            for await (index, identity) in group {
                if identity == .proven {
                    group.cancelAll()
                    return (urls[index], true)
                }
                if identity == .unproven { older = min(older ?? index, index) }
            }
            return older.map { (urls[$0], false) }
        }
    }
}
