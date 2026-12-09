import SwiftUI
import JadeServerKit

/// Account › Jade-Server: finds the server by itself, connects with one tap, or takes an address.
struct JadeServerSection: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var showsAddressField = false
    @State private var isConnecting = false
    @State private var error: String?
    @State private var confirmsDisconnect = false
    @AppStorage("jade.server.responsibleUseSeen") private var responsibleUseSeen = false

    private var server: JadeServerModel { model.jadeServer }

    var body: some View {
        Section {
            if let link = server.link {
                connected(link)
            } else {
                notConnected
            }
        } header: {
            Text("Jade-Server")
        } footer: {
            if server.isConnected {
                Text(Self.responsibleUse)
            } else {
                Text("Jade-Server è facoltativo: aggiunge la ricerca online e le richieste di album. Si installa accanto a Jellyfin, e l'accesso è lo stesso di Jellyfin.")
            }
        }
        .alert("Prima di richiedere", isPresented: Binding(
            get: { server.isConnected && !responsibleUseSeen && !AppModel.isDemo },
            set: { if !$0 { responsibleUseSeen = true } }
        )) {
            Button("Ho capito") { responsibleUseSeen = true }
        } message: {
            Text(Self.responsibleUse)
        }
        .task {
            if !server.isConnected, server.discovery == .idle { await server.discover() }
            if server.isConnected { await server.refreshHealth() }
        }
        .confirmationDialog("Scollegare Jade-Server?", isPresented: $confirmsDisconnect, titleVisibility: .visible) {
            Button("Scollega", role: .destructive) { server.disconnect() }
        } message: {
            Text("Le richieste restano sul server; puoi ricollegarti quando vuoi.")
        }
    }

    @ViewBuilder
    private func connected(_ link: JadeServerLink) -> some View {
        LabeledContent("Collegato a", value: link.baseURL.host() ?? link.baseURL.absoluteString)
        if let health = server.health {
            LabeledContent("Versione", value: health.version)
            statusRow("Jellyfin", ok: health.jellyfinOK)
            if let sources = health.sources {
                if sources.isEmpty { statusRow(String(localized: "Sorgenti"), ok: false) }
                ForEach(sources) { statusRow($0.name, ok: $0.ok) }
            } else {
                statusRow(String(localized: "Sorgente"), ok: health.slskdOK)
            }
        } else {
            statusRow(String(localized: "Server"), ok: false)
        }
        NavigationLink {
            SuggestionSettingsView()
        } label: {
            Label("Suggerimenti", systemImage: "sparkles")
        }
        if link.user.isAdmin {
            NavigationLink {
                LibraryCheckupView()
            } label: {
                Label("Controllo libreria", systemImage: "stethoscope")
            }
        }
        Button("Scollega", role: .destructive) { confirmsDisconnect = true }
    }

    static let responsibleUse = String(localized: "Richiedi solo musica che hai il diritto di avere, come album che hai comprato o con licenza libera. Da dove arriva la decide il tuo Jade-Server, e chi lo gestisce ne è responsabile.")

    private func statusRow(_ title: String, ok: Bool) -> some View {
        LabeledContent(title) { // title arrives already localized
            Label(ok ? String(localized: "Ok") : String(localized: "Non raggiungibile"), systemImage: "circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.caption)
                .foregroundStyle(ok ? Color.green : Color.orange)
        }
    }

    @ViewBuilder
    private var notConnected: some View {
        switch server.discovery {
        case .idle, .searching:
            HStack {
                Text("Cerco Jade-Server…").foregroundStyle(.secondary)
                Spacer()
                ProgressView()
            }
        case .found(let url):
            VStack(alignment: .leading, spacing: 4) {
                Label("Jade-Server trovato", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.green)
                Text("\(url.host() ?? url.absoluteString) · non ancora collegato: tocca Collega")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                Task { await connect { try await server.connect(to: url) } }
            } label: {
                HStack {
                    Text("Collega")
                    Spacer()
                    if isConnecting { ProgressView() }
                }
            }
            .disabled(isConnecting)
        case .notFound:
            Text("Non ho trovato Jade-Server accanto a Jellyfin.").foregroundStyle(.secondary)
            Button("Cerca di nuovo", systemImage: "arrow.clockwise") { Task { await server.discover() } }
        }

        if showsAddressField || server.discovery == .notFound {
            TextField("Indirizzo, per esempio 192.168.1.10:8484", text: $address)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(connectToAddress)
            Button(action: connectToAddress) {
                HStack {
                    Text("Collega a questo indirizzo")
                    Spacer()
                    if isConnecting { ProgressView() }
                }
            }
            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || isConnecting)
        } else {
            Button("Inserisci l'indirizzo a mano") { showsAddressField = true }
        }

        if let error {
            Text(error).font(.footnote).foregroundStyle(.red)
        }
    }

    private func connectToAddress() {
        let typed = address
        Task { await connect { try await server.connect(address: typed) } }
    }

    private func connect(_ action: () async throws -> Void) async {
        isConnecting = true
        error = nil
        defer { isConnecting = false }
        do {
            try await action()
        } catch {
            self.error = error.jadeServerMessage
        }
    }
}
