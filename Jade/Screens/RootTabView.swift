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

    /// `-JadeDemoRoute online|requests|request|checkup|downloads|liked|mix` opens a Jade-Server page (screenshots, demo server).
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
        case "checkup": return .account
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
        .sheet(isPresented: $showsPlayer) {
            PlayerView()
                .presentationDragIndicator(.visible)
        }
        .task { openDemoRoute() }
        .onChange(of: model.pendingRoute) { _, route in
            guard let route else { return }
            model.pendingRoute = nil
            showsPlayer = false
            open(route)
        }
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
