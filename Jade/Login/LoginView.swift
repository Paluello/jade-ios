import SwiftUI
import JellyfinKit

/// First run: a welcome with the logo, then the server (found on the Wi-Fi or typed), then the account.
struct LoginView: View {
    enum Step: Hashable { case server, account }

    @State private var path: [Step] = []
    @State private var address = UserDefaults.standard.string(forKey: "jade.lastServer") ?? ""
    @State private var serverName: String?

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeStep { path.append(.server) }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .server:
                        ServerStep(address: $address, serverName: $serverName) { path.append(.account) }
                    case .account:
                        AccountStep(address: address, serverName: serverName)
                    }
                }
        }
    }
}

private struct WelcomeStep: View {
    let start: () -> Void
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 140, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                .shadow(color: Color.jade.opacity(0.25), radius: 30)
                .scaleEffect(appeared ? 1 : 0.7)
                .opacity(appeared ? 1 : 0)
            VStack(spacing: 10) {
                Text("Benvenuto in Jade")
                    .font(.largeTitle.bold())
                Text("La tua musica di Jellyfin, anche offline.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 32)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 16)
            Spacer()
            VStack(alignment: .leading, spacing: 16) {
                Feature(systemImage: "music.note.house.fill", text: "Tutta la tua libreria, sempre in ordine")
                Feature(systemImage: "arrow.down.circle.fill", text: "Scarica album e playlist per quando sei senza rete")
                Feature(systemImage: "quote.bubble.fill", text: "Testi sincronizzati, coda e AirPlay")
            }
            .opacity(appeared ? 1 : 0)
            Spacer()
            Button(action: start) {
                Text("Inizia").font(.headline).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .background(Capsule().fill(Color.jade))
            }
            .buttonStyle(.plain)
        }
        .padding(28)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) { appeared = true } }
    }
}

private struct Feature: View {
    let systemImage: String
    let text: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage).font(.title2).foregroundStyle(Color.jade).frame(width: 34)
            Text(text).font(.body)
        }
    }
}

private struct ServerStep: View {
    @Environment(AppModel.self) private var model
    @Binding var address: String
    @Binding var serverName: String?
    let next: () -> Void
    @State private var found: [DiscoveredServer] = []
    @State private var searching = true
    @State private var checking = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                if searching {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Cerco Jellyfin sulla rete Wi-Fi…").foregroundStyle(.secondary)
                    }
                } else if found.isEmpty {
                    Label("Nessun server trovato in automatico", systemImage: "wifi.exclamationmark")
                        .foregroundStyle(.secondary)
                }
                ForEach(found) { server in
                    Button {
                        address = server.address
                        Task { await check() }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "server.rack").foregroundStyle(Color.jade).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name).foregroundStyle(.primary)
                                Text(server.address).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                }
            } header: {
                Text("Sulla tua rete")
            }

            Section {
                TextField("Indirizzo del server", text: $address, prompt: Text("es. 192.168.1.5:8096"))
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { Task { await check() } }
            } header: {
                Text("Oppure scrivi l'indirizzo")
            } footer: {
                Text("Quello che usi per aprire Jellyfin nel browser. Con Tailscale usa l'indirizzo del server che inizia con 100. oppure il suo nome MagicDNS.")
            }

            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }

            Section {
                Button {
                    Task { await check() }
                } label: {
                    HStack {
                        Text("Continua").font(.headline)
                        if checking { Spacer(); ProgressView() }
                    }
                }
                .disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .navigationTitle("Il tuo server")
        .refreshable { await search() }
        .task { await search() }
    }

    private func search() async {
        searching = true
        found = await model.discoverServers()
        searching = false
    }

    private func check() async {
        checking = true
        errorMessage = nil
        defer { checking = false }
        do {
            serverName = try await model.checkServer(address: address)
            UserDefaults.standard.set(address, forKey: "jade.lastServer")
            next()
        } catch let error as JellyfinError {
            errorMessage = error.message
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct AccountStep: View {
    @Environment(AppModel.self) private var model
    let address: String
    let serverName: String?
    @State private var username = UserDefaults.standard.string(forKey: "jade.lastUser") ?? ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                TextField("Nome utente", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .onSubmit { Task { await signIn() } }
            } header: {
                Label(serverName ?? address, systemImage: "server.rack")
            } footer: {
                Text("Il tuo account di Jellyfin. Ognuno in famiglia può usare il proprio.")
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
            Section {
                Button {
                    Task { await signIn() }
                } label: {
                    HStack {
                        Text("Accedi").font(.headline)
                        if isWorking { Spacer(); ProgressView() }
                    }
                }
                .disabled(isWorking || username.isEmpty)
            }
        }
        .navigationTitle("Accedi")
        .onAppear { focused = username.isEmpty }
    }

    private func signIn() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await model.signIn(address: address, username: username, password: password)
            UserDefaults.standard.set(username, forKey: "jade.lastUser")
        } catch let error as JellyfinError {
            errorMessage = error.message
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
