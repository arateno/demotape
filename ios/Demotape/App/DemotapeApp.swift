import SwiftUI

@main
struct DemotapeApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(model: model, session: model.session)
                .preferredColorScheme(.dark)
                .tint(Color.demotapeAccent)
                .onAppear {
                    model.start()
                }
                .onChange(of: scenePhase) { phase in
                    model.handleScenePhase(phase)
                }
        }
    }
}
