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
                        // Bindings, not values: this closure is not rebuilt when the address changes.
                        AccountStep(address: $address, serverName: $serverName)
                    }
                }
        }
    }
}

private struct WelcomeStep: View {
    let start: () -> Void
    @Environment(AppModel.self) private var model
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
            // A friend's room needs no Jellyfin account: the music comes from their phone.
            Button {
                model.jamJoin = JamJoinRequest(invite: nil)
            } label: {
                Label("Ho un invito ad ascoltare insieme", systemImage: "person.2.wave.2")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity).frame(height: 44)
            }
            .padding(.top, 6)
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

/// Shared look of the setup screens: small logo, big title, content, yellow button at the bottom.
private struct OnboardingPage<Content: View>: View {
    let title: String
    let subtitle: String
    let buttonTitle: String
    let isWorking: Bool
    let isEnabled: Bool
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image("Logo")
                        .resizable()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title).font(.largeTitle.bold())
                        Text(subtitle).font(.body).foregroundStyle(.secondary)
                    }
                    content
                }
                .padding(24)
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            Button(action: action) {
                HStack(spacing: 10) {
                    if isWorking { ProgressView().tint(.black) }
                    Text(isWorking ? "Un attimo…" : buttonTitle).font(.headline)
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(Capsule().fill(Color.jade.opacity(isEnabled ? 1 : 0.35)))
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled || isWorking)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .frame(maxWidth: 520)
        }
        .background(
            RadialGradient(colors: [Color.jade.opacity(0.14), .clear], center: .topLeading, startRadius: 0, endRadius: 420)
                .ignoresSafeArea()
        )
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A rounded input field in the onboarding style.
private struct OnboardingField<Field: View>: View {
    let systemImage: String
    @ViewBuilder let field: Field

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).foregroundStyle(Color.jade).frame(width: 24)
            field
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.fill.tertiary))
    }
}

private struct ErrorNote: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.orange)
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
        OnboardingPage(title: "Il tuo server", subtitle: "Jade si collega al tuo Jellyfin. Lo cerco sulla rete Wi-Fi, oppure scrivi tu l'indirizzo.",
                       buttonTitle: "Continua", isWorking: checking,
                       isEnabled: !address.trimmingCharacters(in: .whitespaces).isEmpty) {
            Task { await check() }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Sulla tua rete").font(.headline)
                    Spacer()
                    if searching {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Cerca ancora") { Task { await search() } }.font(.subheadline)
                    }
                }
                if !searching && found.isEmpty {
                    Text("Nessun server trovato in automatico. Succede con Tailscale o reti diverse: scrivi l'indirizzo qui sotto.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(found) { server in
                    Button {
                        address = server.address
                        Task { await check() }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "server.rack").font(.title3).foregroundStyle(Color.jade).frame(width: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(server.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                                Text(server.address).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.right.circle.fill").font(.title2).foregroundStyle(Color.jade)
                        }
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.fill.tertiary))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Indirizzo").font(.headline)
                OnboardingField(systemImage: "link") {
                    TextField("es. 192.168.1.5:8096", text: $address)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.continue)
                        .onSubmit { Task { await check() } }
                }
                Text("Quello che usi per aprire Jellyfin nel browser. Con Tailscale usa l'indirizzo del server che inizia con 100. oppure il suo nome MagicDNS.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            if let errorMessage { ErrorNote(message: errorMessage) }
        }
        .task { await search() }
    }

    private func search() async {
        searching = true
        found = await model.discoverServers()
        searching = false
    }

    private func check() async {
        guard !checking else { return }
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
    @Binding var address: String
    @Binding var serverName: String?
    @State private var username = UserDefaults.standard.string(forKey: "jade.lastUser") ?? ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    enum Field { case user, password }

    var body: some View {
        OnboardingPage(title: "Accedi", subtitle: "Usa il tuo account di \(serverName ?? "Jellyfin"). Ognuno in famiglia può avere il proprio.",
                       buttonTitle: "Accedi", isWorking: isWorking, isEnabled: !username.isEmpty) {
            Task { await signIn() }
        } content: {
            HStack(spacing: 10) {
                Image(systemName: "server.rack").foregroundStyle(Color.jade)
                Text(serverName ?? address).font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.fill.quaternary))

            VStack(spacing: 12) {
                OnboardingField(systemImage: "person.fill") {
                    TextField("Nome utente", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .user)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                }
                OnboardingField(systemImage: "key.fill") {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit { Task { await signIn() } }
                }
            }

            if let errorMessage { ErrorNote(message: errorMessage) }
        }
        .onAppear { focus = username.isEmpty ? .user : .password }
    }

    private func signIn() async {
        guard !isWorking else { return }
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
