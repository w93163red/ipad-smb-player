import SwiftUI

@main
struct IPadPlayerApp: App {
    @State private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        // The library stays mounted under the player so the navigation path,
        // search and scroll position survive a play session.
        LibraryView()
            .fullScreenCover(isPresented: Binding(
                get: { app.activeSession != nil },
                set: { presenting in
                    if !presenting, app.activeSession != nil { app.closeSession() }
                }
            )) {
                if let session = app.activeSession {
                    PlayerScreen(session: session)
                        .environment(app)
                }
            }
    }
}
