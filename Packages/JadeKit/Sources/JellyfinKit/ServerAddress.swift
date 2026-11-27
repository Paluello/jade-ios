import Foundation

/// Turns what a person types in the "server address" field into base URLs to try.
public struct ServerAddress: Sendable, Hashable {
    /// Base URLs to try, in order. Without a scheme, `https` is tried before `http`.
    /// The result never ends with a slash; path prefix (reverse proxy) and port are kept.
    public static func candidates(from input: String) throws -> [URL] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { throw JellyfinError.invalidAddress }

        let lower = trimmed.lowercased()
        let hasScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        let raw = hasScheme ? [trimmed] : ["https://" + trimmed, "http://" + trimmed]

        return try raw.map { string in
            var s = string
            while s.hasSuffix("/") { s.removeLast() }
            guard let url = URL(string: s), let host = url.host, !host.isEmpty else {
                throw JellyfinError.invalidAddress
            }
            return url
        }
    }
}
