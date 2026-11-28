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
    /// Jade green: deeper on light backgrounds, brighter on dark ones.
    static let jade = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.31, green: 0.82, blue: 0.65, alpha: 1)
            : UIColor(red: 0.05, green: 0.42, blue: 0.32, alpha: 1)
    })
}
