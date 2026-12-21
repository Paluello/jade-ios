/// Errors surfaced by `JellyfinClient`. The app maps each case to an Italian message.
public enum JellyfinError: Error, Equatable, Sendable {
    case invalidAddress
    case serverUnreachable
    /// The server answered too slowly: it is there, so the app is not offline.
    case timedOut
    case unsupportedVersion(String)
    case invalidCredentials
    case http(Int)
    case decoding
    /// A Jellyfin answered, but it is not the server the person signed in to.
    case otherServer
}
