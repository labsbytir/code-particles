import SwiftUI

@main
struct CodeParticlesApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Code Particles")
                .frame(minWidth: 900, minHeight: 600)
        }
        .windowResizability(.contentMinSize)
    }
}
