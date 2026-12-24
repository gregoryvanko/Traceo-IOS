import SwiftUI

@main struct TraceoApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .commands { TraceoCommands() }
    }
}
