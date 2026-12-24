import SwiftUI
import UIKit
import JadeJam
import JadeServerKit

/// Background downloads wake the app when they finish; iOS hands over a completion handler for that.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var backgroundCompletion: (() -> Void)?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // For images from the web (online search, requests). The library's covers are kept by CoverLibrary.
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 200 << 20)
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        Self.backgroundCompletion = completionHandler
    }
}

@main
struct JadeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(.jade)
                .preferredColorScheme(.dark)
                .task { await model.ensureStarted() }
                // An invite to "Ascolta insieme" (the host's QR, read by the Camera, opens jade://jam?…).
                .onOpenURL { url in
                    // The QR of a Jade-Server's /pair page opens jade://pair?…
                    if let pair = JadeBridge.PairInvite(url.absoluteString) {
                        model.pendingPairInvite = pair
                        // Not signed in yet: the first-run "Ho Jade-Server" step picks it up.
                        if case .signedIn = model.phase { model.showsServerSetup = true }
                        return
                    }
                    guard let invite = JamInvite.parse(url.absoluteString) else { return }
                    if model.jamGuest.isActive || model.jamHost.isOpen { return }
                    model.jamJoin = JamJoinRequest(invite: invite)
                }
                .sheet(item: Binding(get: { model.jamJoin }, set: { model.jamJoin = $0 })) { request in
                    JamJoinSheet(invite: request.invite, defaultName: model.session?.userName ?? "")
                        .environment(model)
                        .tint(.jade)
                        .preferredColorScheme(.dark)
                }
                // Without an account there is no app around the room: it takes the whole screen.
                // Signed in, the room lives in the usual mini player and player (RootTabView).
                .fullScreenCover(isPresented: Binding(get: { model.database == nil && model.jamGuest.status != .idle },
                                                      set: { if !$0 { model.jamGuest.dismiss() } })) {
                    JamGuestPlayerView()
                        .environment(model)
                        .tint(.jade)
                        .preferredColorScheme(.dark)
                }
                .fullScreenCover(isPresented: Binding(get: { model.showsServerSetup }, set: { model.showsServerSetup = $0 })) {
                    JadeServerSetupView()
                        .environment(model)
                        .tint(.jade)
                        .preferredColorScheme(.dark)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { model.syncInBackground(); model.reportPlays(); model.checkRoute() }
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
