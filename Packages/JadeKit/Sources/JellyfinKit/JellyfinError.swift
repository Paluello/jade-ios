/// Errors surfaced by `JellyfinClient`. The app maps each case to an Italian message.
public enum JellyfinError: Error, Equatable, Sendable {
    case invalidAddress
    case serverUnreachable
    case unsupportedVersion(String)
    case invalidCredentials
    case http(Int)
    case decoding
}
