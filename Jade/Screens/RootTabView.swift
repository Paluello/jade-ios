import SwiftUI
import JadeCore

enum AppTab: Hashable {
    case home, library, account, search
}

/// The four tabs, with the mini-player riding on the Liquid Glass tab bar like in Apple Music.
/// On iPad the tabs become a sidebar.
struct RootTabView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: AppTab = Self.initialTab
    @State private var homePath = NavigationPath()
    @State private var libraryPath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var showsPlayer = ProcessInfo.processInfo.arguments.contains("-JadeDemoPlayer")
    @State private var showsDemoCheckup = false
    @State private var showsDemoConnection = false

    /// `-JadeDemoRoute online|requests|request|checkup|connection|downloads|liked|mix` opens a Jade-Server page (screenshots, demo server).
    private static var demoRoute: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-JadeDemoRoute"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// `-JadeDemoTab library|search|account` picks the first tab (screenshots).
    private static var initialTab: AppTab {
        switch demoRoute {
        case "online": return .search
        case "requests", "request", "downloads", "liked": return .library
        case "checkup", "connection": return .account
        default: break
        }
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-JadeDemoTab"), i + 1 < args.count else { return .home }
        switch args[i + 1] {
        case "library": return .library
        case "search": return .search
        case "account": return .account
        default: return .home
        }
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                NavigationStack(path: $homePath) { HomeView().libraryDestinations() }
                    .task {
                        // `-JadeDemoAlbum`: open an album page (screenshots).
                        if ProcessInfo.processInfo.arguments.contains("-JadeDemoAlbum"), homePath.isEmpty,
                           let album = try? model.database?.album(id: "demo-al-smiths") {
                            homePath.append(album)
                        }
                        // `-JadeDemoArtist`: open an artist page (screenshots).
                        if ProcessInfo.processInfo.arguments.contains("-JadeDemoArtist"), homePath.isEmpty,
                           let artist = try? model.database?.artist(forAlbum: "demo-al-bigthief") {
                            homePath.append(artist)
                        }
                    }
            }
            Tab("Libreria", systemImage: "square.stack.fill", value: AppTab.library) {
                NavigationStack(path: $libraryPath) { LibraryHomeView().libraryDestinations() }
            }
            Tab("Impostazioni", systemImage: "gearshape.fill", value: AppTab.account) {
                NavigationStack {
                    SettingsView()
                        .libraryDestinations()
                        .navigationDestination(isPresented: $showsDemoCheckup) { LibraryCheckupView() }
                        .navigationDestination(isPresented: $showsDemoConnection) { ConnectionPage() }
                }
            }
            Tab(value: AppTab.search, role: .search) {
                NavigationStack(path: $searchPath) { SearchView().libraryDestinations() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayerView { showsPlayer = true }
        }
        .sheet(isPresented: Binding(get: { showsPlayer }, set: { shown in
            // Closing the player also closes "Jam finita", already read there.
            if !shown { model.jamGuest.dismiss() }
            showsPlayer = shown
        })) {
            Group {
                if model.jamGuest.status == .idle { PlayerView() } else { JamGuestPlayerView() }
            }
            .presentationDragIndicator(.visible)
            .alert("Sei in una Jam", isPresented: leavesJam(inPlayer: true)) { leaveJamButtons } message: { leaveJamMessage }
        }
        // Joining a Jam opens the player, once the sheet with the invite has gone.
        .task(id: model.jamGuest.status) {
            guard case .connecting = model.jamGuest.status else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { showsPlayer = true }
        }
        // An invite opened with the player on screen: the player makes room for it.
        .onChange(of: model.jamJoin != nil) { _, joining in if joining { showsPlayer = false } }
        .alert("Jam finita", isPresented: Binding(get: { jamEnd != nil && !showsPlayer }, set: { if !$0 { model.jamGuest.dismiss() } })) {
            Button("OK") { model.jamGuest.dismiss() }
        } message: {
            Text(jamEnd ?? "")
        }
        .alert("Sei in una Jam", isPresented: leavesJam(inPlayer: false)) { leaveJamButtons } message: { leaveJamMessage }
        .task { openDemoRoute() }
        .onChange(of: model.pendingRoute) { _, route in
            guard let route else { return }
            model.pendingRoute = nil
            showsPlayer = false
            open(route)
        }
    }

    /// Why the Jam ended, while the guest hasn't read it yet.
    private var jamEnd: String? {
        if case .ended(let reason) = model.jamGuest.status { return reason }
        return nil
    }

    private func leavesJam(inPlayer: Bool) -> Binding<Bool> {
        Binding(get: { model.asksToLeaveJam && showsPlayer == inPlayer }, set: { if !$0 { model.asksToLeaveJam = false } })
    }

    @ViewBuilder private var leaveJamButtons: some View {
        Button("Esci dalla Jam", role: .destructive) { Task { await model.jamGuest.leave() } }
        Button("Resta", role: .cancel) {}
    }

    private var leaveJamMessage: some View {
        Text("Per ascoltare la tua musica esci prima dalla Jam. Per aggiungere brani alla coda di tutti usa il + nel lettore.")
    }

    /// Opens an album or artist page on top of the current tab (Impostazioni has no music pages: Library takes it).
    private func open(_ route: AppRoute) {
        if tab == .account { tab = .library }
        switch route {
        case .album(let album): append(album)
        case .artist(let artist): append(artist)
        }
    }

    private func openDemoRoute() {
        guard AppModel.isDemo, let route = Self.demoRoute else { return }
        switch route {
        case "online": searchPath.append(OnlineSearchRoute(query: "Vento Basso"))
        case "requests": libraryPath.append(LibraryRoute.requests)
        case "request":
            libraryPath.append(LibraryRoute.requests)
            libraryPath.append(RequestRoute(id: 41))
        case "checkup": showsDemoCheckup = true
        case "connection": showsDemoConnection = true
        case "downloads": libraryPath.append(LibraryRoute.downloads)
        case "liked": libraryPath.append(LibraryRoute.liked)
        case "mix":
            Task {
                if let today = await model.loadHomeMixes().mixes.first { homePath.append(today) }
            }
        default: break
        }
    }

    private func append<V: Hashable>(_ value: V) {
        switch tab {
        case .home: homePath.append(value)
        case .search: searchPath.append(value)
        case .library, .account: libraryPath.append(value)
        }
    }
}

/// Offline and sync status, shown in the toolbar of Home and Library.
struct SyncStatusItem: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if model.isOffline {
                Label("Offline", systemImage: "wifi.slash")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
            } else if model.isSyncing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(model.syncShortLabel).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(model.syncHeadline). \(model.syncDetail)")
            }
        }
    }
}
