import SwiftUI
import JadeServerKit
import JellyfinKit

/// First run: a welcome with the logo, then how to reach the music: Jellyfin (found on the Wi-Fi or typed)
/// or Jade-Server (its QR or code, from any network), then the account.
struct LoginView: View {
    enum Step: Hashable { case choice, server, pair, account, awayAccount }

    @Environment(AppModel.self) private var model
    @State private var path: [Step] = []
    @State private var address = UserDefaults.standard.string(forKey: "jade.lastServer") ?? ""
    @State private var serverName: String?

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeStep { path.append(.choice) }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .choice:
                        ChoiceStep { path.append($0 ? .pair : .server) }
                    case .server:
                        ServerStep(address: $address, serverName: $serverName) { path.append(.account) }
                    case .pair:
                        PairStep(serverName: $serverName) { path.append(.awayAccount) }
                    case .account:
                        // Bindings, not values: this closure is not rebuilt when the address changes.
                        AccountStep(address: $address, serverName: $serverName)
                    case .awayAccount:
                        AccountStep(address: $address, serverName: $serverName, away: true)
                    }
                }
        }
        // The QR of a Jade-Server's /pair page read by the Camera app: straight to the pairing step.
        .onChange(of: model.pendingPairInvite) { _, invite in
            guard invite != nil, path.last != .pair else { return }
            path = [.choice, .pair]
        }
        .onAppear {
            if model.pendingPairInvite != nil { path = [.choice, .pair] }
            if let demo = Self.demoPath {
                serverName = "Casa"
                path = demo
            }
        }
    }

    /// `-JadeDemoOnboarding welcome|choice|server|pair|account|away` stops the demo at that step (screenshots).
    private static var demoPath: [Step]? {
        guard let step = AppModel.demoOnboarding else { return nil }
        switch step {
        case "choice": return [.choice]
        case "server": return [.choice, .server]
        case "pair": return [.choice, .pair]
        case "account": return [.choice, .server, .account]
        case "away": return [.choice, .pair, .awayAccount]
        default: return []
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
                Feature(systemImage: "music.note.house.fill", text: String(localized: "Tutta la tua libreria, sempre in ordine"))
                Feature(systemImage: "arrow.down.circle.fill", text: String(localized: "Scarica album e playlist per quando sei senza rete"))
                Feature(systemImage: "quote.bubble.fill", text: String(localized: "Testi sincronizzati, coda e AirPlay"))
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
    /// Off where the keyboard is up from the start and the fields need the room.
    var showsLogo = true
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if showsLogo {
                        Image("Logo")
                            .resizable()
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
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
                    Text(isWorking ? String(localized: "Un attimo…") : buttonTitle).font(.headline)
                }
                .foregroundStyle(isEnabled ? Color.black : Color.white.opacity(0.55))
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(Capsule().fill(isEnabled ? Color.jade : Color(.tertiarySystemFill)))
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
        OnboardingPage(title: String(localized: "Il tuo server"), subtitle: String(localized: "Jade si collega al tuo Jellyfin. Lo cerco sulla rete Wi-Fi, oppure scrivi tu l'indirizzo."),
                       buttonTitle: String(localized: "Continua"), isWorking: checking,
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
    /// Signed in through Jade-Server's bridge, from any network.
    var away = false
    @State private var username = UserDefaults.standard.string(forKey: "jade.lastUser") ?? ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @FocusState private var focus: Field?

    enum Field { case user, password }

    var body: some View {
        OnboardingPage(title: String(localized: "Accedi"), subtitle: String(localized: "Usa il tuo account di \(serverName ?? "Jellyfin"). Ognuno in famiglia può avere il proprio."),
                       buttonTitle: String(localized: "Accedi"), isWorking: isWorking, isEnabled: !username.isEmpty, showsLogo: false) {
            Task { await signIn() }
        } content: {
            HStack(spacing: 10) {
                Image(systemName: "server.rack").foregroundStyle(Color.jade)
                VStack(alignment: .leading, spacing: 2) {
                    Text(away ? serverName ?? "Jellyfin" : serverName ?? address).font(.subheadline.weight(.semibold))
                    if away {
                        Text("Tramite Jade-Server").font(.caption).foregroundStyle(.secondary)
                    }
                }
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
            if away {
                try await model.signInAway(username: username, password: password)
            } else {
                try await model.signIn(address: address, username: username, password: password)
            }
            UserDefaults.standard.set(username, forKey: "jade.lastUser")
        } catch let error as JellyfinError {
            errorMessage = error.message
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// "Come arrivi alla tua musica?": Jellyfin directly, or through Jade-Server from anywhere.
private struct ChoiceStep: View {
    let next: (_ jadeServer: Bool) -> Void
    @State private var jadeServer = false

    var body: some View {
        OnboardingPage(title: String(localized: "Come ti colleghi?"), subtitle: String(localized: "Jade usa il tuo Jellyfin. Se hai anche Jade-Server puoi configurare tutto da qualunque rete, anche fuori casa."),
                       buttonTitle: String(localized: "Continua"), isWorking: false, isEnabled: true) {
            next(jadeServer)
        } content: {
            VStack(spacing: 12) {
                ChoiceCard(title: "Jellyfin", text: String(localized: "Lo cerco sulla rete Wi-Fi di casa, oppure scrivi tu l'indirizzo."),
                           systemImage: "server.rack", selected: !jadeServer) { jadeServer = false }
                ChoiceCard(title: String(localized: "Ho Jade-Server"), text: String(localized: "Inquadri il QR o incolli il codice della sua pagina :8484/pair. Funziona anche fuori casa."),
                           systemImage: "qrcode.viewfinder", selected: jadeServer) { jadeServer = true }
            }
        }
    }
}

private struct ChoiceCard: View {
    let title: String
    let text: String
    let systemImage: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: systemImage).font(.title2).foregroundStyle(Color.jade).frame(width: 34)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(selected ? Color.jade : Color.secondary)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.fill.tertiary))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? Color.jade : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Pairing with Jade-Server's /pair page, from any network: then Jellyfin's sign-in goes through it.
private struct PairStep: View {
    @Environment(AppModel.self) private var model
    @Binding var serverName: String?
    let next: () -> Void
    @State private var code = ""
    @State private var working = false
    @State private var errorMessage: String?
    @State private var lastCode: String?

    var body: some View {
        OnboardingPage(title: "Jade-Server", subtitle: String(localized: "Sul computer apri la pagina di Jade-Server (l'indirizzo del NAS con :8484/pair alla fine) e premi Abbina un telefono."),
                       buttonTitle: String(localized: "Abbina con il codice"), isWorking: working,
                       isEnabled: JadeBridge.PairInvite(code) != nil) {
            if let invite = JadeBridge.PairInvite(code) { Task { await pair(invite) } }
        } content: {
            QRCamera { text in
                guard !working, text != lastCode, let invite = JadeBridge.PairInvite(text) else { return }
                lastCode = text
                Task { await pair(invite) }
            }
            .frame(height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay { if working { ProgressView().controlSize(.large) } }
            VStack(alignment: .leading, spacing: 10) {
                Text("Oppure incolla il codice").font(.headline)
                OnboardingField(systemImage: "doc.on.clipboard") {
                    TextField("Copia il codice dalla pagina", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.continue)
                        .onSubmit { if let invite = JadeBridge.PairInvite(code) { Task { await pair(invite) } } }
                }
                Text("Il QR e il codice valgono 10 minuti e per un solo telefono. Jade-Server deve essere alla 1.6 o più nuovo.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let errorMessage { ErrorNote(message: errorMessage) }
        }
        .task {
            if let invite = model.pendingPairInvite {
                model.pendingPairInvite = nil
                await pair(invite)
            }
        }
        .onChange(of: model.pendingPairInvite) { _, invite in
            guard let invite else { return }
            model.pendingPairInvite = nil
            Task { await pair(invite) }
        }
    }

    private func pair(_ invite: JadeBridge.PairInvite) async {
        guard !working else { return }
        working = true
        errorMessage = nil
        defer { working = false }
        do {
            serverName = try await model.startAwaySignIn(with: invite)
            next()
        } catch let error as JellyfinError {
            errorMessage = error.message
            lastCode = nil
        } catch {
            errorMessage = JadeServerSetupView.message(for: error)
            lastCode = nil
        }
    }
}
