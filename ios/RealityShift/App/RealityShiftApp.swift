import SwiftUI

@main
struct RealityShiftApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .preferredColorScheme(.dark)
                .onChange(of: scenePhase) { _, phase in
                    // Never keep the camera (or a cloud stream) running in the background.
                    if phase == .background {
                        model.stopCamera()
                        if model.mode == .studio { Task { await model.leaveStudio(); model.stopCamera() } }
                    }
                }
        }
    }
}
