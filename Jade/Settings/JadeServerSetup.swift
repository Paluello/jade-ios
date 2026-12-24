import AVFoundation
import SwiftUI
import VisionKit
import JadeServerKit
import JellyfinKit

/// What a greyed-out Jade-Server page explains when tapped.
enum JadeServerFeature: String, Identifiable {
    case suggestions, checkup, online, requests
    var id: String { rawValue }

    var title: String {
        switch self {
        case .suggestions: String(localized: "I suggerimenti arrivano da Jade-Server")
        case .checkup: String(localized: "Il controllo della libreria lo fa Jade-Server")
        case .online: String(localized: "La ricerca online passa da Jade-Server")
        case .requests: String(localized: "Le richieste di album passano da Jade-Server")
        }
    }

    var text: String {
        switch self {
        case .suggestions: String(localized: "Jade-Server tiene i tuoi ascolti a casa tua e da lì propone musica simile. Per vederli, collega il tuo Jade-Server: ci vuole un minuto.")
        case .checkup: String(localized: "Jade-Server guarda le cartelle della musica e trova gli album doppi. Collegalo per vedere cosa ha trovato.")
        case .online: String(localized: "Jade-Server cerca gli album che non hai e li aggiunge a Jellyfin. Collegalo per cercare oltre la tua libreria.")
        case .requests: String(localized: "Jade-Server prende le richieste di album e le porta in Jellyfin. Collegalo per chiedere quello che manca.")
        }
    }

    var systemImage: String {
        switch self {
        case .suggestions: "sparkles"
        case .checkup: "checkmark.seal"
        case .online: "globe"
        case .requests: "tray.full"
        }
    }

    var color: Color {
        switch self {
        case .suggestions: .purple
        case .checkup: .orange
        case .online: .blue
        case .requests: .gray
        }
    }
}

/// The sheet over a greyed-out page: what it needs, and the way to get it.
struct JadeServerNeededSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let feature: JadeServerFeature

    var body: some View {
        VStack(spacing: 16) {
            SettingsIcon(systemImage: feature.systemImage, color: feature.color, size: 60)
                .padding(.top, 28)
            Text(feature.title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(feature.text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer(minLength: 8)
            SetupButton(String(localized: "Collega Jade-Server")) { dismiss(); model.openServerSetup() }
            SetupButton(String(localized: "Non ce l'ho: come si installa"), style: .secondary) { dismiss(); model.openServerSetup(install: true) }
            Button("Non ora") { dismiss() }
                .frame(height: 44)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }
}

// MARK: - The pairing guide

/// "Hai un Jade-Server?": after the first sign-in, from Impostazioni, or from a jade://pair link.
struct JadeServerSetupView: View {
    enum Step: Hashable { case search, manual, scan, install, done }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Step] = []
    @State private var pairing = false
    @State private var error: String?

    var body: some View {
        NavigationStack(path: $path) {
            SetupIntro(path: $path)
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .search: SetupSearch(path: $path)
                    case .manual: SetupManual(path: $path)
                    case .scan: SetupScan(path: $path)
                    case .install: SetupInstall(path: $path)
                    case .done: SetupDone()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Chiudi", systemImage: "xmark") { dismiss() }
                    }
                }
        }
        .overlay {
            if pairing {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView().controlSize(.large)
                        Text("Abbino Jade-Server…").font(.headline)
                    }
                }
            }
        }
        .alert("Non riesco ad abbinarlo", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("Ok", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
        .task {
            if model.serverSetupInstall {
                model.serverSetupInstall = false
                path = [.install]
            }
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
        pairing = true
        defer { pairing = false }
        do {
            try await model.pairJadeServer(with: invite)
            path = [.done]
        } catch {
            self.error = Self.message(for: error)
        }
    }

    static func message(for error: Error) -> String {
        if case JadeServerError.api(let code, _) = error, code == "pair_refused" {
            return String(localized: "Il codice è scaduto o è già stato usato. Ricarica la pagina di Jade-Server e riprova con quello nuovo.")
        }
        if let error = error as? JadeServerError { return error.message }
        return String(localized: "Jade-Server non risponde. Controlla che sia acceso e aggiornato alla 1.5, poi riprova. (\(error.localizedDescription))")
    }
}

private struct SetupIntro: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var path: [JadeServerSetupView.Step]

    var body: some View {
        SetupPage {
            SetupHero(systemImage: "server.rack")
            Text("Hai un Jade-Server?").font(.largeTitle.bold()).multilineTextAlignment(.center)
            Text("È un piccolo programma che gira accanto a Jellyfin. Non serve, ma con lui Jade fa di più:")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 18) {
                SetupFeature(systemImage: "globe", color: .green, title: String(localized: "Musica anche fuori casa"), text: String(localized: "Senza VPN e senza aprire porte"))
                SetupFeature(systemImage: "sparkles", color: .purple, title: String(localized: "Suggerimenti per te"), text: String(localized: "Dai tuoi ascolti, non da quelli di altri"))
                SetupFeature(systemImage: "tray.full", color: .gray, title: String(localized: "Richieste di album"), text: String(localized: "Chiedi quello che manca nella libreria"))
            }
            .padding(.top, 6)
        } buttons: {
            SetupButton(String(localized: "Cerca sulla rete di casa")) { path.append(.search) }
            SetupButton(String(localized: "Non ce l'ho, continua"), style: .secondary) { dismiss() }
            Button("Cos'è e come si installa") { path.append(.install) }.frame(height: 40)
        }
    }
}

private struct SetupSearch: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [JadeServerSetupView.Step]
    @State private var connecting = false
    @State private var error: String?

    private var server: JadeServerModel { model.jadeServer }

    var body: some View {
        SetupPage {
            SetupHero(systemImage: "server.rack")
            switch server.discovery {
            case .idle, .searching:
                Text("Cerco…").font(.largeTitle.bold())
                ProgressView().padding(.top, 8)
                Text("Guardo sulla rete di casa, accanto a Jellyfin.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            case .found(let url):
                Text("Trovato!").font(.largeTitle.bold())
                Text("Sulla rete di casa c'è Jade-Server. Abbinalo a questo iPhone: si usa lo stesso accesso di Jellyfin, non c'è niente da scrivere.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    SettingsIcon(systemImage: "server.rack", color: .jade, iconColor: .black)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Jade-Server").font(.headline)
                        Text([server.health.map { String(localized: "Versione \($0.version)") }, url.host()].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Circle().fill(.green).frame(width: 9, height: 9)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
            case .notFound:
                Text("Non lo trovo sulla rete").font(.largeTitle.bold()).multilineTextAlignment(.center)
                Text("Succede se il telefono è su un'altra rete, se il Wi-Fi tiene separati i dispositivi o se Jade-Server è spento.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
        } buttons: {
            if case .found(let url) = server.discovery {
                SetupButton(connecting ? String(localized: "Un attimo…") : String(localized: "Abbina"), working: connecting) {
                    Task { await pair(url) }
                }
                Button("Non è il mio, ne ho un altro") { path.append(.manual) }.frame(height: 40)
            } else if server.discovery == .notFound {
                SetupButton(String(localized: "Abbina con il QR o il codice")) { path.append(.manual) }
                SetupButton(String(localized: "Cerca di nuovo"), style: .secondary) { Task { await server.discover() } }
                Button("Non ho ancora Jade-Server: come si installa") { path.append(.install) }.frame(height: 40)
            }
        }
        .task { await server.discover() }
    }

    private func pair(_ url: URL) async {
        connecting = true
        error = nil
        defer { connecting = false }
        do {
            try await model.pairJadeServer(at: url)
            path.append(.done)
        } catch {
            self.error = JadeServerSetupView.message(for: error)
        }
    }
}

private struct SetupManual: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [JadeServerSetupView.Step]
    @State private var code = ""
    @State private var address = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Text("Abbinalo dalla pagina web di Jade-Server: funziona da qualunque rete, anche fuori casa.")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
            Section("Abbina da qui") {
                Button {
                    path.append(.scan)
                } label: {
                    SettingsLabel(String(localized: "Scansiona il QR"), systemImage: "qrcode.viewfinder", color: .gray, subtitle: String(localized: "Dalla pagina del server, sul computer"))
                }
                TextField("Incolla qui il codice", text: $code, axis: .vertical)
                    .lineLimit(1...3)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    Task { await pairWithCode() }
                } label: {
                    HStack { Text("Abbina con il codice"); Spacer(); if working { ProgressView() } }
                }
                .disabled(JadeBridge.PairInvite(code) == nil || working)
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Dov'è la pagina del server?").font(.headline)
                    Text("Dal computer di casa apri l'indirizzo del NAS con :8484/pair alla fine, per esempio nas.local:8484/pair. C'è un QR e il pulsante \"Copia il codice\". Valgono 10 minuti e per un solo telefono.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            Section {
                TextField("Indirizzo, per esempio 192.168.1.10:8484", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Collega a questo indirizzo") { Task { await connectToAddress() } }
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || working)
            } header: {
                Text("Con l'indirizzo")
            } footer: {
                Text("Solo a casa, e per i Jade-Server più vecchi della 1.5.")
            }
            if let error {
                Section { Text(error).font(.footnote).foregroundStyle(.orange) }
            }
            Section {
                Button("Non ho ancora Jade-Server: come si installa") { path.append(.install) }
            }
        }
        .navigationTitle("Abbina a mano")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pairWithCode() async {
        guard let invite = JadeBridge.PairInvite(code) else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            try await model.pairJadeServer(with: invite)
            path.append(.done)
        } catch {
            self.error = JadeServerSetupView.message(for: error)
        }
    }

    private func connectToAddress() async {
        working = true
        error = nil
        defer { working = false }
        do {
            let urls = try JadeServerClient.candidates(from: address)
            guard let (url, _) = await JadeServerClient.find(among: urls, transport: URLSessionTransport()) else {
                throw JadeServerError.unreachable
            }
            try await model.pairJadeServer(at: url)
            path.append(.done)
        } catch {
            self.error = JadeServerSetupView.message(for: error)
        }
    }
}

private struct SetupScan: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [JadeServerSetupView.Step]
    @State private var working = false
    @State private var error: String?
    @State private var lastCode: String?

    var body: some View {
        VStack(spacing: 18) {
            QRCamera { text in
                guard !working, text != lastCode, let invite = JadeBridge.PairInvite(text) else { return }
                lastCode = text
                Task { await pair(invite) }
            }
            .frame(height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay { if working { ProgressView().controlSize(.large) } }
            Text("Sul computer: pagina di Jade-Server (:8484/pair) › **Abbina un telefono**. Il QR vale 10 minuti e per un solo telefono.")
                .font(.subheadline).foregroundStyle(.secondary)
            if let error {
                Text(error).font(.footnote).foregroundStyle(.orange)
            }
            Spacer()
        }
        .padding(20)
        .navigationTitle("Inquadra il QR")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pair(_ invite: JadeBridge.PairInvite) async {
        working = true
        error = nil
        defer { working = false }
        do {
            try await model.pairJadeServer(with: invite)
            path.append(.done)
        } catch {
            self.error = JadeServerSetupView.message(for: error)
            lastCode = nil
        }
    }
}

private struct SetupInstall: View {
    @Binding var path: [JadeServerSetupView.Step]

    var body: some View {
        SetupPage(alignment: .leading) {
            Text("Installare Jade-Server").font(.largeTitle.bold())
            Text("Va sulla stessa macchina di Jellyfin (un NAS o un computer sempre acceso) con Docker. È gratis e open source.")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 18) {
                SetupStep(number: 1, title: String(localized: "Scarica il progetto"), text: String(localized: "Da GitHub, nella cartella dei container del NAS."))
                SetupStep(number: 2, title: String(localized: "Avvialo con Docker"), text: String(localized: "Un comando: docker compose up -d. La guida spiega cosa scrivere nel file delle impostazioni."))
                SetupStep(number: 3, title: String(localized: "Torna qui e collega"), text: String(localized: "Jade lo trova da sola sulla rete di casa."))
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        } buttons: {
            Link(destination: URL(string: "https://github.com/Paluello/jade-server#readme")!) {
                Text("Apri la guida su GitHub").font(.headline).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(Capsule().fill(Color.jade))
            }
            SetupButton(String(localized: "L'ho installato: cerca"), style: .secondary) { path.append(.search) }
        }
    }
}

private struct SetupDone: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SetupPage {
            SetupHero(systemImage: "checkmark", color: .green)
            Text("Abbinato").font(.largeTitle.bold())
            Text(model.jadeServer.bridgeInfo != nil
                 ? String(localized: "Da ora Jade raggiunge Jade-Server da sola: direttamente a casa, con iroh fuori. Se cambia l'indirizzo del NAS non devi fare niente.")
                 : String(localized: "Jade-Server è collegato. Per usarlo fuori casa aggiornalo alla 1.5 o più recente."))
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(spacing: 0) {
                row(String(localized: "Strada"), model.jadeServer.isDirect ? String(localized: "Diretto") : model.bridge.path.map { "iroh · \($0.text)" } ?? (model.bridge.isOpen ? "iroh" : String(localized: "Rete di casa")))
                Divider().padding(.leading, 16)
                row(String(localized: "Fuori casa"), model.jadeServer.bridgeInfo != nil ? String(localized: "Pronto") : String(localized: "Non ancora"))
            }
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        } buttons: {
            SetupButton(String(localized: "Continua")) { dismiss() }
        }
        .navigationBarBackButtonHidden()
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack { Text(title); Spacer(); Text(value).foregroundStyle(.secondary) }
            .padding(.horizontal, 16).frame(minHeight: 48)
    }
}

// MARK: - Pieces

private struct SetupPage<Content: View, Buttons: View>: View {
    var alignment: HorizontalAlignment = .center
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    init(alignment: HorizontalAlignment = .center, @ViewBuilder content: () -> Content, @ViewBuilder buttons: () -> Buttons) {
        self.alignment = alignment
        self.content = content()
        self.buttons = buttons()
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: alignment, spacing: 16) { content }
                    .padding(24)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
            }
            VStack(spacing: 10) { buttons }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
                .frame(maxWidth: 520)
        }
        .background(
            RadialGradient(colors: [Color.jade.opacity(0.12), .clear], center: .top, startRadius: 0, endRadius: 420)
                .ignoresSafeArea()
        )
    }
}

private struct SetupHero: View {
    let systemImage: String
    var color: Color = .jade

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 40, weight: .semibold))
            .foregroundStyle(.black)
            .frame(width: 84, height: 84)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(color))
            .padding(.top, 8)
            .accessibilityHidden(true)
    }
}

private struct SetupFeature: View {
    let systemImage: String
    let color: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            SettingsIcon(systemImage: systemImage, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SetupStep: View {
    let number: Int
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)").font(.headline).foregroundStyle(Color.jade)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color(.tertiarySystemFill)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

struct SetupButton: View {
    enum Style { case primary, secondary }
    let title: String
    var style: Style = .primary
    var working = false
    let action: () -> Void

    init(_ title: String, style: Style = .primary, working: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.style = style
        self.working = working
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if working { ProgressView().tint(style == .primary ? .black : .white) }
                Text(title).font(.headline)
            }
            .foregroundStyle(style == .primary ? Color.black : Color.white)
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(Capsule().fill(style == .primary ? Color.jade : Color(.tertiarySystemFill)))
        }
        .buttonStyle(.plain)
        .disabled(working)
    }
}

/// The scanner with the camera permission around it: VisionKit counts as unavailable until the person
/// has answered, so Jade asks first and shows the camera right after the yes.
struct QRCamera: View {
    let onCode: (String) -> Void
    @State private var asked = AVCaptureDevice.authorizationStatus(for: .video) != .notDetermined

    var body: some View {
        Group {
            if AppModel.isDemo {
                Color(.secondarySystemBackground)
                    .overlay { Image(systemName: "qrcode.viewfinder").font(.system(size: 72)).foregroundStyle(.secondary) }
            } else if !asked {
                Color(.secondarySystemBackground).overlay { ProgressView() }
            } else if DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
                QRScanner(onCode: onCode)
            } else {
                ContentUnavailableView("Fotocamera non disponibile", systemImage: "camera",
                                       description: Text("Permetti a Jade di usare la Fotocamera in Impostazioni di iPhone, oppure inquadra il QR con l'app Fotocamera."))
            }
        }
        .task {
            guard !asked, !AppModel.isDemo else { return }
            _ = await AVCaptureDevice.requestAccess(for: .video)
            asked = true
        }
    }
}

/// The camera, reading QR codes (VisionKit). Also used by the first-run pairing.
struct QRScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                qualityLevel: .balanced, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let text = code.payloadStringValue { onCode(text) }
            }
        }
    }
}
