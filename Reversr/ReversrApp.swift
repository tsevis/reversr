import SwiftUI

@main
struct ReversrApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Reversr", id: "main") {
            ContentView(model: delegate.model)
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

/// Owns the work, so that closing the window does not lose it and quitting asks first.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = ReverseModel()

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isWorking else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Reversr is still working."
        alert.informativeText = "If you quit now, videos that are not finished will not be saved. The originals are not affected."
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "Quit")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        // Quit only once the unfinished file has been cleaned up.
        Task {
            await model.cancelAndWait()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

private struct AboutMenuItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("About Reversr") { openWindow(id: SplashView.windowID) }
    }
}
