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
                status
            }
            .padding(24)
            Spacer(minLength: 0)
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
            Text("Drop a video here").font(.headline)
            Button("Choose Video…", action: chooseVideo)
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

    @ViewBuilder private var status: some View {
        switch model.phase {
        case .idle:
            Text("Plays the video, and its sound, from the end to the start.")
                .font(.caption).foregroundStyle(.secondary)
        case .working(let fraction):
            HStack(alignment: .bottom) {
                ProgressView(value: fraction) { Text("Reversing…") }
                Button("Cancel", action: model.cancel).keyboardShortcut(.cancelAction)
            }
        case .cancelling:
            ProgressView { Text("Cancelling…") }.controlSize(.small)
        case .done(let url):
            HStack {
                Label(url.lastPathComponent, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        show(panel) { askWhereToSave(input: $0) }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !model.isWorking, !isChoosing, let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, error in
            DispatchQueue.main.async {
                guard let url else {
                    model.reject(error?.localizedDescription ?? "The dropped file could not be opened.")
                    return
                }
                guard Self.isMovie(url) else {
                    model.reject("“\(url.lastPathComponent)” is not a video.")
                    return
                }
                isChoosing = true
                Task {
                    try? await Task.sleep(for: Self.dropSettleTime)
                    askWhereToSave(input: url)
                }
            }
        }
        return true
    }

    private static func isMovie(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
        return type?.conforms(to: .movie) ?? false
    }

    private func askWhereToSave(input: URL) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.quickTimeMovie]
        panel.directoryURL = input.deletingLastPathComponent()
        panel.nameFieldStringValue = input.deletingPathExtension().lastPathComponent + "-reversed.mov"
        show(panel) { model.start(input: input, output: $0) }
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
