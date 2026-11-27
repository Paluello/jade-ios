import SwiftUI
import JadeCore

enum LibrarySection: String, CaseIterable, Identifiable {
    case artists, albums
    var id: String { rawValue }
    var title: String { self == .artists ? "Artisti" : "Album" }
    var icon: String { self == .artists ? "music.mic" : "square.stack" }
}

/// iPhone: tabs. iPad: sidebar with the selected section beside it.
struct LibraryView: View {
    let database: AppDatabase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selection: LibrarySection? = .artists

    var body: some View {
        if sizeClass == .regular {
            NavigationSplitView {
                List(LibrarySection.allCases, selection: $selection) { section in
                    Label(section.title, systemImage: section.icon).tag(section)
                }
                .navigationTitle("Jade")
                .toolbar { LibraryToolbar() }
            } detail: {
                NavigationStack {
                    content(for: selection ?? .artists)
                }
            }
        } else {
            TabView {
                ForEach(LibrarySection.allCases) { section in
                    NavigationStack {
                        content(for: section).toolbar { LibraryToolbar() }
                    }
                    .tabItem { Label(section.title, systemImage: section.icon) }
                }
            }
        }
    }

    @ViewBuilder
    private func content(for section: LibrarySection) -> some View {
        switch section {
        case .artists: ArtistsView(database: database)
        case .albums: AlbumsView(database: database, artistId: nil, title: "Album")
        }
    }
}

/// Discreet offline / sync status and the sign-out action.
struct LibraryToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if model.isOffline {
                Label("Offline", systemImage: "wifi.slash")
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if model.isSyncing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    if let progress = model.syncProgress, progress.total > 0 {
                        Text("\(progress.done)/\(progress.total)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if let name = model.session?.userName { Text(name) }
                Button("Aggiorna libreria", systemImage: "arrow.clockwise") { model.syncInBackground() }
                Button("Esci", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    Task { await model.signOut() }
                }
            } label: {
                Image(systemName: "person.crop.circle")
            }
        }
    }
}
