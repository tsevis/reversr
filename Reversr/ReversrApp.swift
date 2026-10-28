import SwiftUI

@main
struct ReversrApp: App {
    var body: some Scene {
        Window("Reversr", id: "main") {
            ContentView()
                .frame(minWidth: 420, minHeight: 320)
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                AboutMenuItem()
            }
        }

        Window("About Reversr", id: SplashView.windowID) {
            SplashView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
    }
}

private struct AboutMenuItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("About Reversr") { openWindow(id: SplashView.windowID) }
    }
}
