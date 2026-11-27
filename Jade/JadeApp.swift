import SwiftUI

@main
struct JadeApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.start() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.syncInBackground() }
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .starting:
            ProgressView()
        case .signedOut:
            LoginView()
        case .signedIn(let database):
            LibraryView(database: database)
        case .failed(let message):
            ContentUnavailableView("Jade non riesce ad aprire la libreria", systemImage: "exclamationmark.triangle", description: Text(message))
        }
    }
}
