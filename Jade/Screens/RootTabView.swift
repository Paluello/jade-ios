import SwiftUI
import JadeCore

enum AppTab: Hashable {
    case home, library, account, search
}

/// The four tabs, with the mini-player riding on the Liquid Glass tab bar like in Apple Music.
/// On iPad the tabs become a sidebar.
struct RootTabView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: AppTab = .home
    @State private var showsPlayer = false

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                NavigationStack { HomeView().libraryDestinations() }
            }
            Tab("Libreria", systemImage: "square.stack.fill", value: AppTab.library) {
                NavigationStack { LibraryHomeView().libraryDestinations() }
            }
            Tab("Account", systemImage: "person.crop.circle", value: AppTab.account) {
                NavigationStack { AccountView() }
            }
            Tab(value: AppTab.search, role: .search) {
                NavigationStack { SearchView().libraryDestinations() }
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
                    if let progress = model.syncProgress, progress.total > 0 {
                        Text("\(progress.done)/\(progress.total)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel("Sincronizzazione in corso")
            }
        }
    }
}
