import SwiftUI

@main
struct JadeApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(.jade)
                .preferredColorScheme(.dark)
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
            RootTabView().id(ObjectIdentifier(database))
        case .failed(let message):
            ContentUnavailableView("Jade non riesce ad aprire la libreria", systemImage: "exclamationmark.triangle", description: Text(message))
        }
    }
}

extension Color {
    /// Giallo Jade (#FFC93C). The app is dark-first: yellow on black, black text on yellow buttons.
    static let jade = Color(red: 1.0, green: 0.788, blue: 0.235)
}
