import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A signed-in Jellyfin user on one server. Stored in the Keychain by the app.
public struct JellyfinSession: Codable, Sendable, Equatable {
    public let baseURL: URL
    public let serverId: String
    public let userId: String
    public let userName: String
    public let accessToken: String

    public init(baseURL: URL, serverId: String, userId: String, userName: String, accessToken: String) {
        self.baseURL = baseURL
        self.serverId = serverId
        self.userId = userId
        self.userName = userName
        self.accessToken = accessToken
    }
}

private struct AuthenticationResult: Decodable {
    struct User: Decodable {
        let id: String
        let name: String
        enum CodingKeys: String, CodingKey { case id = "Id", name = "Name" }
    }
    let accessToken: String
    let serverId: String
    let user: User
    enum CodingKeys: String, CodingKey { case accessToken = "AccessToken", serverId = "ServerId", user = "User" }
}

extension JellyfinClient {
    public init(session: JellyfinSession, identity: ClientIdentity, transport: HTTPTransport) {
        self.init(baseURL: session.baseURL, identity: identity, transport: transport, token: session.accessToken)
    }

    public func withToken(_ token: String) -> JellyfinClient {
        JellyfinClient(baseURL: baseURL, identity: identity, transport: transport, token: token)
    }

    public func authenticate(username: String, password: String) async throws -> JellyfinSession {
        let body = try JSONSerialization.data(withJSONObject: ["Username": username, "Pw": password])
        let data = try await send(request("POST", "Users/AuthenticateByName", body: body))
        let result: AuthenticationResult = try decode(data)
        return JellyfinSession(baseURL: baseURL, serverId: result.serverId, userId: result.user.id, userName: result.user.name, accessToken: result.accessToken)
    }
}
