import SwiftUI
import JadeCore
import JadeJam
import JadeServerKit
import JellyfinKit

// MARK: - Account

/// Impostazioni › profile: the Jellyfin account and "Esci".
struct AccountPage: View {
    @Environment(AppModel.self) private var model
    @State private var confirmsSignOut = false

    var body: some View {
        List {
            if let session = model.session {
                Section {
                    VStack(spacing: 8) {
                        UserAvatar(name: session.userName, size: 84)
                        Text(session.userName).font(.title2.bold())
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    LabeledContent("Utente", value: session.userName)
                    if let host = model.homeServerAddress {
                        LabeledContent("Indirizzo", value: host)
                    }
                } header: {
                    Text("Jellyfin")
                } footer: {
                    Text("La foto e il nome si cambiano da Jellyfin.")
                }
            }
            Section {
                Button("Esci", role: .destructive) { confirmsSignOut = true }
                    .frame(maxWidth: .infinity)
            } footer: {
                Text(model.downloads.doneCount > 0 ? String(localized: "Uscendo, i brani scaricati vengono tolti da questo iPhone.") : String(localized: "Uscendo, la libreria locale viene cancellata; torna al prossimo accesso."))
            }
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Uscire da Jade?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button(model.downloads.doneCount > 0 ? String(localized: "Esci ed elimina i download") : String(localized: "Esci"), role: .destructive) {
                Task { await model.signOut() }
            }
        } message: {
            if model.downloads.doneCount > 0 {
                Text("I \(model.downloads.doneCount) brani scaricati (\(ByteCountFormatter.string(fromByteCount: model.downloads.downloadedBytes, countStyle: .file))) verranno eliminati da questo iPhone. Potrai riscaricarli dopo aver fatto di nuovo l'accesso.")
            } else {
                Text("La libreria locale viene cancellata; torna al prossimo accesso.")
            }
        }
    }
}

// MARK: - Connection

/// Impostazioni › Connessione: the state, how Jellyfin and Jade-Server are reached, the route and the relay.
/// Signed in through Jade-Server: Jade looks for Jellyfin at home by itself on the Wi-Fi; here it can be typed.
/// Without it everything still works through Jade-Server: at home the direct way is faster.
private struct HomeAddressSection: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Section {
            TextField("es. 192.168.1.5:8096", text: $address)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button {
                Task { await save() }
            } label: {
                HStack { Text("Usa questo indirizzo"); Spacer(); if working { ProgressView() } }
            }
            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || working)
            if let error {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
        } header: {
            Text("Jellyfin a casa")
        } footer: {
            Text("Hai configurato Jade da fuori casa, tramite Jade-Server. Quando sei sul Wi-Fi di casa Jade cerca Jellyfin da sola; se non lo trova scrivi qui l'indirizzo che usi nel browser. Non è obbligatorio: tutto funziona già tramite Jade-Server, download compresi, ma a casa la strada diretta è più veloce.")
        }
    }

    private func save() async {
        working = true
        error = nil
        defer { working = false }
        do {
            try await model.setHomeAddress(address)
        } catch let failure as JellyfinError {
            error = failure.message
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ConnectionPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage(JamNetwork.relayKey) private var relay = ""

    var body: some View {
        List {
            Section { ConnectionStatusRow(large: true) }
            Section("Come arriva la musica") {
                LabeledContent {
                    Text(model.jellyfinViaBridge ? String(localized: "Tramite Jade-Server") : (model.isOffline ? String(localized: "Non raggiungibile") : String(localized: "Diretto")))
                } label: {
                    SettingsLabel("Jellyfin", systemImage: "music.note", color: .blue,
                                  subtitle: model.homeIsUnknown ? String(localized: "Indirizzo di casa non ancora trovato") : model.homeServerAddress)
                }
                LabeledContent {
                    Text(serverRoute)
                } label: {
                    SettingsLabel("Jade-Server", systemImage: "server.rack", color: .jade, iconColor: .black,
                                  subtitle: model.jadeServer.isConnected ? (model.jadeServer.isDirect ? String(localized: "Abbinato") : String(localized: "Abbinato, tramite iroh")) : String(localized: "Non abbinato"))
                }
            }
            if model.homeIsUnknown {
                HomeAddressSection()
            }
            if model.jadeServer.bridgeInfo != nil {
                Section {
                    routeChoice(.automatic, title: String(localized: "Automatica"), detail: String(localized: "Diretto a casa, tramite Jade-Server fuori"))
                    routeChoice(.bridge, title: String(localized: "Sempre tramite Jade-Server"), detail: String(localized: "Anche a casa, se il Wi-Fi tiene separati i dispositivi"))
                } header: {
                    Text("Strada per Jellyfin")
                }
            }
            Section {
                TextField("Relay personale (facoltativo)", text: $relay)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } header: {
                Text("Relay")
            } footer: {
                Text("I relay servono solo quando due dispositivi non riescono a vedersi direttamente: di base Jade usa quelli gratuiti di iroh, che vedono dati cifrati, mai la musica. Scrivi qui l'indirizzo solo se hai un relay tuo. Vale anche per Ascolta insieme.")
            }
            if let problem = model.bridge.problem {
                Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote) }
            }
            Section {
                Button {
                    model.checkRoute()
                } label: {
                    HStack {
                        Text("Controlla di nuovo")
                        Spacer()
                        if model.isCheckingRoute { ProgressView() }
                    }
                }
                .disabled(model.isCheckingRoute)
            }
        }
        .navigationTitle("Connessione")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var serverRoute: String {
        guard model.jadeServer.isConnected else { return "—" }
        if AppModel.demoAway { return AppModel.demoPath.title }
        if model.jadeServer.isDirect { return String(localized: "Diretto") }
        if let path = model.bridge.path { return path.title }
        switch model.bridge.state {
        case .connecting: return String(localized: "Mi collego…")
        case .failed: return String(localized: "Non risponde")
        case .closed: return model.jadeServer.bridgeInfo == nil ? String(localized: "Indirizzo di casa") : String(localized: "Chiuso")
        case .open: return "iroh"
        }
    }

    private func routeChoice(_ route: AppModel.JellyfinRoute, title: String, detail: String) -> some View {
        Button {
            model.jellyfinRoute = route
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if model.jellyfinRoute == route {
                    Image(systemName: "checkmark").foregroundStyle(Color.jade).fontWeight(.semibold)
                }
            }
        }
        .accessibilityAddTraits(model.jellyfinRoute == route ? .isSelected : [])
    }
}

// MARK: - Library

struct LibraryPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section {
                LabeledContent("Artisti", value: count { try $0.artistCount() })
                LabeledContent("Album", value: count { try $0.albumCount() })
                LabeledContent("Brani", value: count { try $0.trackCount() })
                LabeledContent("Testi sul telefono", value: model.lyricsCount.formatted())
            }
            Section {
                Button {
                    model.syncInBackground(full: true, userInitiated: true)
                } label: {
                    SettingsLabel(String(localized: "Aggiorna libreria"), systemImage: "arrow.clockwise", color: .blue, titleColor: .jade)
                }
                .disabled(model.isSyncing || model.isOffline)
                if model.isSyncing { SyncProgressRow() }
            } footer: {
                Text("Jade si aggiorna da sola quando la apri. Questo rilegge tutto da capo, anche in background. La ricerca guarda anche dentro i testi delle canzoni, anche senza connessione.")
            }
        }
        .navigationTitle("Libreria")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func count(_ read: (AppDatabase) throws -> Int) -> String {
        guard let database = model.database, let value = try? read(database) else { return "—" }
        return value.formatted()
    }
}

// MARK: - Downloads

struct DownloadsPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DownloadManager.wifiOnlyKey) private var wifiOnly = false
    @State private var confirmsDelete = false

    var body: some View {
        List {
            Section {
                LabeledContent("Spazio usato", value: ByteCountFormatter.string(fromByteCount: model.downloads.downloadedBytes, countStyle: .file))
                LabeledContent("Brani scaricati", value: model.downloads.doneCount.formatted())
                LabeledContent("Copertine", value: ByteCountFormatter.string(fromByteCount: model.covers.store.bytes, countStyle: .file))
            } footer: {
                Text("Le copertine della libreria si salvano da sole su questo iPhone quando sei in Wi-Fi, così si vedono anche senza connessione.")
            }
            if model.downloads.activeCount > 0 || model.downloads.failedCount > 0 {
                Section("Adesso") {
                    if model.downloads.activeCount > 0 {
                        LabeledContent("In download", value: "\(model.downloads.activeCount)")
                    }
                    if model.downloads.failedCount > 0 {
                        Button("Riprova i \(model.downloads.failedCount) non riusciti", systemImage: "arrow.clockwise") { model.downloads.retryFailed() }
                    }
                }
            }
            Section {
                Toggle("Scarica solo con Wi-Fi", isOn: $wifiOnly)
                    .onChange(of: wifiOnly) { model.downloads.wifiOnlyChanged() }
            } footer: {
                Text("A casa i download arrivano direttamente da Jellyfin e vanno avanti anche con Jade chiusa. Fuori casa passano da Jade-Server: iOS li continua in background finché può, il resto riprende quando riapri Jade.")
            }
            Section {
                Button("Elimina tutti i download", role: .destructive) { confirmsDelete = true }
                    .frame(maxWidth: .infinity)
                    .disabled(model.downloads.states.isEmpty)
            } footer: {
                Text("I brani scaricati si ascoltano anche senza connessione. Si scarica il file originale, nella qualità del server.")
            }
        }
        .navigationTitle("Download")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Eliminare tutti i brani scaricati?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) { Task { await model.downloads.removeAll() } }
        }
    }
}

// MARK: - Ascolta insieme

struct JamSettingsPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage(JamNetwork.nameKey) private var name = ""
    @State private var showsHost = false
    @State private var showsJoin = false

    var body: some View {
        List {
            Section {
                Button {
                    showsHost = true
                } label: {
                    SettingsLabel(model.jamHost.isOpen ? String(localized: "Stanza aperta") : String(localized: "Apri una stanza"), systemImage: "person.2.wave.2.fill", color: .pink,
                                  subtitle: model.jamHost.isOpen ? String(localized: "\(model.jamHost.guests.count) in ascolto") : String(localized: "Fino a 5 amici, anche da casa loro"))
                }
                .disabled(model.jamGuest.isActive)
                Button {
                    showsJoin = true
                } label: {
                    SettingsLabel(String(localized: "Entra con un invito"), systemImage: "ticket", color: .gray)
                }
                .disabled(model.jamHost.isOpen || model.jamGuest.isActive)
            } footer: {
                if model.jamGuest.isActive { Text("Sei già in una Jam: la trovi nel lettore.") }
            }
            Section {
                TextField(model.session?.userName ?? String(localized: "Il tuo nome"), text: $name)
                    .textInputAutocapitalization(.words)
            } header: {
                Text("Il tuo nome nella stanza")
            } footer: {
                Text("Gli amici vedono questo nome accanto ai brani che aggiungi. Il relay si cambia in Impostazioni › Connessione.")
            }
        }
        .navigationTitle("Ascolta insieme")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsHost) { JamHostSheet() }
        .sheet(isPresented: $showsJoin) { JamJoinSheet(invite: nil, defaultName: model.session?.userName ?? "") }
    }
}

// MARK: - Aspetto e informazioni

struct AppearancePage: View {
    static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return short
    }

    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    var body: some View {
        List {
            AppIconSection()
            Section("Informazioni") {
                LabeledContent("Versione", value: "\(Self.version) (\(build))")
                Link(destination: URL(string: "https://github.com/Paluello/jade-ios")!) {
                    LabeledContent("Codice sorgente", value: "GitHub")
                }
                Link("Segnala un problema", destination: URL(string: "https://github.com/Paluello/jade-ios/issues")!)
                Link("Licenza", destination: URL(string: "https://github.com/Paluello/jade-ios/blob/main/LICENSE")!)
            }
        }
        .navigationTitle("Aspetto e informazioni")
        .navigationBarTitleDisplayMode(.inline)
    }
}
