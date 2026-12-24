import SwiftUI
import JadeServerKit

/// The pages of Impostazioni.
enum SettingsRoute: Hashable {
    case account, connection, library, downloads, jadeServer, suggestions, checkup, jam, appearance
}

/// Impostazioni: who you are, how Jade is connected, then a list like the iPhone's Settings.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var needed: JadeServerFeature?

    private var server: JadeServerModel { model.jadeServer }

    var body: some View {
        List {
            if let session = model.session {
                Section {
                    NavigationLink(value: SettingsRoute.account) {
                        HStack(spacing: 14) {
                            UserAvatar(name: session.userName, size: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.userName).font(.headline)
                                Text("Jellyfin · account e uscita").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Section {
                NavigationLink(value: SettingsRoute.connection) { ConnectionStatusRow() }
            }
            Section {
                NavigationLink(value: SettingsRoute.library) {
                    SettingsLabel(String(localized: "Libreria"), systemImage: "music.note", color: .blue,
                                  value: model.isSyncing ? String(localized: "Si aggiorna…") : nil)
                }
                NavigationLink(value: SettingsRoute.downloads) {
                    SettingsLabel(String(localized: "Download"), systemImage: "arrow.down", color: .green,
                                  value: model.downloads.downloadedBytes > 0 ? ByteCountFormatter.string(fromByteCount: model.downloads.downloadedBytes, countStyle: .file) : nil)
                }
            }
            Section("Jade-Server") {
                if let link = server.link {
                    NavigationLink(value: SettingsRoute.jadeServer) {
                        SettingsLabel("Jade-Server", systemImage: "server.rack", color: .jade, iconColor: .black,
                                      value: server.health?.version)
                    }
                    NavigationLink(value: SettingsRoute.suggestions) {
                        SettingsLabel(String(localized: "Suggerimenti"), systemImage: "sparkles", color: .purple)
                    }
                    if link.user.isAdmin {
                        NavigationLink(value: SettingsRoute.checkup) {
                            SettingsLabel(String(localized: "Controllo libreria"), systemImage: "checkmark.seal", color: .orange)
                        }
                    }
                } else {
                    Button {
                        model.openServerSetup()
                    } label: {
                        SettingsLabel(String(localized: "Collega Jade-Server"), systemImage: "link", color: .jade, iconColor: .black,
                                      subtitle: String(localized: "Fuori casa, suggerimenti, richieste"), titleColor: .jade)
                    }
                    Button { needed = .suggestions } label: { LockedRow(title: String(localized: "Suggerimenti"), systemImage: "sparkles") }
                    Button { needed = .checkup } label: { LockedRow(title: String(localized: "Controllo libreria"), systemImage: "checkmark.seal") }
                }
            }
            Section {
                NavigationLink(value: SettingsRoute.jam) {
                    SettingsLabel(String(localized: "Ascolta insieme"), systemImage: "person.2.fill", color: .pink,
                                  value: model.jamHost.isOpen ? String(localized: "Stanza aperta") : nil)
                }
                NavigationLink(value: SettingsRoute.appearance) {
                    SettingsLabel(String(localized: "Aspetto e informazioni"), systemImage: "paintpalette.fill", color: .indigo, value: AppearancePage.version)
                }
            }
        }
        .navigationTitle("Impostazioni")
        .navigationDestination(for: SettingsRoute.self) { route in
            switch route {
            case .account: AccountPage()
            case .connection: ConnectionPage()
            case .library: LibraryPage()
            case .downloads: DownloadsPage()
            case .jadeServer: JadeServerPage()
            case .suggestions: SuggestionSettingsView()
            case .checkup: LibraryCheckupView()
            case .jam: JamSettingsPage()
            case .appearance: AppearancePage()
            }
        }
        .sheet(item: $needed) { feature in
            JadeServerNeededSheet(feature: feature)
                .presentationDetents([.medium, .large])
        }
        .task { if server.isConnected { await server.refreshHealth() } }
    }
}

/// A row with a coloured square icon, as in the iPhone's Settings.
struct SettingsLabel: View {
    let title: String
    let systemImage: String
    let color: Color
    var iconColor: Color = .white
    var subtitle: String?
    var value: String?
    var titleColor: Color = .primary

    init(_ title: String, systemImage: String, color: Color, iconColor: Color = .white,
         subtitle: String? = nil, value: String? = nil, titleColor: Color = .primary) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
        self.iconColor = iconColor
        self.subtitle = subtitle
        self.value = value
        self.titleColor = titleColor
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(systemImage: systemImage, color: color, iconColor: iconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(titleColor)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            if let value { Text(value).foregroundStyle(.secondary) }
        }
    }
}

struct SettingsIcon: View {
    let systemImage: String
    let color: Color
    var iconColor: Color = .white
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(iconColor)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(color))
            .accessibilityHidden(true)
    }
}

/// A Jade-Server page shown greyed out with a lock: tapping it explains what is missing.
private struct LockedRow: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(systemImage: systemImage, color: Color(.systemGray4), iconColor: .secondary)
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Serve Jade-Server")
    }
}

/// The Jellyfin profile picture, or the first letter on yellow.
struct UserAvatar: View {
    @Environment(AppModel.self) private var model
    let name: String
    let size: CGFloat

    var body: some View {
        AsyncImage(url: model.avatarURL) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.jade)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - Connection state

extension AppModel.ConnectionState {
    var title: String {
        switch self {
        case .home: String(localized: "A casa")
        case .awayDirect: String(localized: "Fuori casa")
        case .awayRelay: String(localized: "Fuori casa, tramite relay")
        case .connecting: String(localized: "Mi collego…")
        case .homeUnreachable: String(localized: "Casa non risponde")
        case .offline: String(localized: "Offline")
        case .homeOnly: String(localized: "Solo a casa")
        }
    }

    var color: Color {
        switch self {
        case .home, .awayDirect: .green
        case .awayRelay: .jade
        case .connecting, .homeOnly: .gray
        case .homeUnreachable, .offline: .orange
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house.fill"
        case .awayDirect: "globe"
        case .awayRelay: "point.3.connected.trianglepath.dotted"
        case .connecting: "link"
        case .homeUnreachable: "server.rack"
        case .offline: "wifi.slash"
        case .homeOnly: "wifi"
        }
    }
}

extension AppModel {
    /// The second line under the state, in words.
    var connectionDetail: String {
        switch connection {
        case .home:
            if !jadeServer.isDirect, let path = bridge.path { return String(localized: "Tutto diretto · Jade-Server \(path.rttMs) ms") }
            return String(localized: "Sulla rete di casa, tutto diretto")
        case .awayDirect(let ms): return String(localized: "Tramite Jade-Server · diretto, \(ms) ms")
        case .awayRelay(let ms): return String(localized: "Tramite Jade-Server · relay, \(ms) ms")
        case .connecting: return String(localized: "Cerco Jellyfin, poi Jade-Server")
        case .homeUnreachable: return String(localized: "Jade-Server spento o senza rete: suonano i brani scaricati")
        case .offline: return hasNetwork ? String(localized: "Jellyfin non risponde: suonano i brani scaricati") : String(localized: "Nessuna rete: suonano i brani scaricati")
        case .homeOnly: return String(localized: "Jellyfin diretto · nessun Jade-Server")
        }
    }

    /// Opens the Jade-Server pairing guide, at the start or at "come si installa".
    func openServerSetup(install: Bool = false) {
        serverSetupInstall = install
        showsServerSetup = true
    }
}

/// The state of the connection, as a card: a coloured dot, the state and a line of detail.
struct ConnectionStatusRow: View {
    @Environment(AppModel.self) private var model
    var large = false

    var body: some View {
        let state = model.connection
        HStack(spacing: 12) {
            Image(systemName: state.systemImage)
                .font(.system(size: large ? 22 : 18, weight: .semibold))
                .foregroundStyle(state.color)
                .frame(width: large ? 44 : 38, height: large ? 44 : 38)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(state.color.opacity(0.16)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Circle().fill(state.color).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(state.title).font(.headline)
                }
                Text(model.connectionDetail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
