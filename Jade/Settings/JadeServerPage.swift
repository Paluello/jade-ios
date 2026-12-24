import SwiftUI
import JadeServerKit
import JellyfinKit

/// Impostazioni › Jade-Server, once paired: how it is reached, what it can do, and "Scollega".
struct JadeServerPage: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsDisconnect = false

    private var server: JadeServerModel { model.jadeServer }

    static let responsibleUse = String(localized: "Richiedi solo musica che hai il diritto di avere, come album che hai comprato o con licenza libera. Da dove arriva la decide il tuo Jade-Server, e chi lo gestisce ne è responsabile.")

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    SettingsIcon(systemImage: "server.rack", color: .jade, iconColor: .black, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Circle().fill(statusColor).frame(width: 8, height: 8).accessibilityHidden(true)
                            Text(statusTitle).font(.headline)
                        }
                        Text(statusDetail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            if let health = server.health {
                Section("Stato") {
                    LabeledContent("Versione", value: health.version)
                    statusRow("Jellyfin", ok: health.jellyfinOK)
                    if let sources = health.sources {
                        if sources.isEmpty { statusRow(String(localized: "Sorgenti"), ok: false) }
                        ForEach(sources) { statusRow($0.id == "import" ? String(localized: "Cartella di importazione") : $0.name, ok: $0.ok) }
                    } else {
                        statusRow(String(localized: "Sorgente"), ok: health.slskdOK)
                    }
                    if server.bridgeInfo != nil {
                        statusRow(String(localized: "Fuori casa"), ok: true, okText: String(localized: "Pronto"))
                    } else {
                        LabeledContent("Fuori casa", value: String(localized: "Serve Jade-Server 1.5"))
                    }
                }
            }
            Section {
                NavigationLink(value: SettingsRoute.suggestions) {
                    SettingsLabel(String(localized: "Suggerimenti"), systemImage: "sparkles", color: .purple, subtitle: String(localized: "Ascolti, salute della libreria, nascosti"))
                }
                if server.link?.user.isAdmin == true {
                    NavigationLink(value: SettingsRoute.checkup) {
                        SettingsLabel(String(localized: "Controllo libreria"), systemImage: "checkmark.seal", color: .orange, subtitle: String(localized: "Album doppi e cestino"))
                    }
                }
                NavigationLink(value: LibraryRoute.requests) {
                    SettingsLabel(String(localized: "Richieste"), systemImage: "tray.full", color: .gray,
                                  value: server.summary.needsYou > 0 ? String(localized: "\(server.summary.needsYou) da vedere") : nil)
                }
            }
            Section {
                Button("Scollega Jade-Server", role: .destructive) { confirmsDisconnect = true }
                    .frame(maxWidth: .infinity)
            } footer: {
                Text(Self.responsibleUse)
            }
        }
        .navigationTitle("Jade-Server")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await server.refreshHealth() }
        .task { await server.refreshHealth() }
        .confirmationDialog("Scollegare Jade-Server?", isPresented: $confirmsDisconnect, titleVisibility: .visible) {
            Button("Scollega", role: .destructive) { Task { await model.unpairJadeServer() } }
        } message: {
            Text("Le richieste restano sul server. Fuori casa Jade non lo raggiungerà più finché non lo abbini di nuovo.")
        }
    }

    private var statusTitle: String {
        if server.isDirect { return String(localized: "Abbinato") }
        switch model.bridge.state {
        case .open: return String(localized: "Abbinato")
        case .connecting: return String(localized: "Mi collego…")
        case .failed: return String(localized: "Non risponde")
        case .closed: return server.bridgeInfo == nil ? String(localized: "Collegato") : String(localized: "Abbinato")
        }
    }

    private var statusColor: Color {
        if server.isDirect { return server.health == nil ? .orange : .green }
        switch model.bridge.state {
        case .open, .closed: return server.health == nil ? .orange : .green
        case .connecting: return .gray
        case .failed: return .orange
        }
    }

    private var statusDetail: String {
        let version = server.health.map { String(localized: " · versione \($0.version)") } ?? ""
        if server.isDirect { return String(localized: "Diretto") + version }
        if let path = model.bridge.path { return "iroh · \(path.text)" + version }
        if case .failed(let message) = model.bridge.state { return message }
        if server.bridgeInfo == nil { return String(localized: "Con l'indirizzo di casa") + version }
        return "iroh" + version
    }

    private func statusRow(_ title: String, ok: Bool, okText: String = String(localized: "Ok")) -> some View {
        LabeledContent(title) {
            Label(ok ? okText : String(localized: "Non raggiungibile"), systemImage: "circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.caption)
                .foregroundStyle(ok ? Color.green : Color.orange)
        }
    }
}
