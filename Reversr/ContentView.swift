import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    /// The drop animation is over by then; until it is, the app cannot really become active.
    private static let dropSettleTime = Duration.milliseconds(400)

    @ObservedObject var model: ReverseModel
    @State private var isTargeted = false
    @State private var isChoosing = false
    @State private var splashShown = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                dropZone
                StatusView(model: model)
            }
            .padding(24)
            .frame(maxHeight: .infinity, alignment: .top)
            Divider()
            StatusBar()
        }
        .onAppear {
            if !splashShown {
                splashShown = true
                openWindow(id: SplashView.windowID)
            }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            Image(systemName: "backward.fill").font(.system(size: 40))
            Text("Drop videos here").font(.headline)
            Button("Choose Videos…", action: chooseVideo)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6]))
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
        )
        .disabled(model.isWorking || isChoosing)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted, perform: handleDrop)
    }

    private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = true
        show(panel) { _ in askWhereToSave(panel.urls) }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !model.isWorking, !isChoosing, !providers.isEmpty else { return false }
        isChoosing = true
        DroppedFiles.load(providers) { urls in
            Task {
                try? await Task.sleep(for: Self.dropSettleTime)
                askWhereToSave(urls)
            }
        }
        return true
    }

    /// One video: a file name. Many: a folder, where they get names of their own.
    private func askWhereToSave(_ urls: [URL]) {
        let videos = urls.filter(DroppedFiles.isMovie)
        let rejected = urls.filter { !DroppedFiles.isMovie($0) }
        guard let first = videos.first else {
            isChoosing = false
            model.reject(Self.complaint(about: rejected))
            return
        }
        if videos.count == 1 {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.quickTimeMovie]
            panel.directoryURL = first.deletingLastPathComponent()
            panel.nameFieldStringValue = OutputName.proposed(for: first)
            show(panel) { model.start(videos, rejected: rejected, to: .file($0)) }
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.directoryURL = first.deletingLastPathComponent()
            panel.message = "Choose a folder for the \(videos.count) reversed videos."
            panel.prompt = "Save Here"
            show(panel) { model.start(videos, rejected: rejected, to: .folder($0)) }
        }
    }

    private static func complaint(about rejected: [URL]) -> String {
        switch rejected.count {
        case 0: return "The dropped files could not be opened."
        case 1: return "“\(rejected[0].lastPathComponent)” is not a video."
        default: return "None of these files is a video."
        }
    }

    /// Never `runModal`: a drop is still under way when its file arrives, and a modal loop
    /// would hold it open, leaving the dragged icon on screen and the panel without focus.
    private func show(_ panel: NSSavePanel, then use: @escaping (URL) -> Void) {
        isChoosing = true
        // After a drop the app the file came from is still the active one.
        NSApp.activate()
        panel.begin { response in
            isChoosing = false
            if response == .OK, let url = panel.url { use(url) }
        }
    }
}
