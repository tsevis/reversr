import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var model: ReverseModel
    @State private var isTargeted = false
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
        .disabled(model.isWorking)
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
        if panel.runModal() == .OK, let url = panel.url { askWhereToSave(input: url) }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !model.isWorking, let provider = providers.first else { return false }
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
                askWhereToSave(input: url)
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
        guard panel.runModal() == .OK, let output = panel.url else { return }
        model.start(input: input, output: output)
    }
}
