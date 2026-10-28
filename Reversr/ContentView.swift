import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    private enum Phase {
        case idle
        case working(Double)
        case done(URL)
        case failed(String)
    }

    @State private var phase = Phase.idle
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

    private var isWorking: Bool {
        if case .working = phase { return true }
        return false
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
        .disabled(isWorking)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted, perform: handleDrop)
    }

    @ViewBuilder private var status: some View {
        switch phase {
        case .idle:
            Text("Plays the video, and its sound, from the end to the start.")
                .font(.caption).foregroundStyle(.secondary)
        case .working(let fraction):
            ProgressView(value: fraction) { Text("Reversing…") }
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
        guard !isWorking, let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            DispatchQueue.main.async { askWhereToSave(input: url) }
        }
        return true
    }

    private func askWhereToSave(input: URL) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.quickTimeMovie]
        panel.directoryURL = input.deletingLastPathComponent()
        panel.nameFieldStringValue = input.deletingPathExtension().lastPathComponent + "-reversed.mov"
        guard panel.runModal() == .OK, let output = panel.url else { return }
        run(input: input, output: output)
    }

    private func run(input: URL, output: URL) {
        phase = .working(0)
        Task {
            do {
                try await VideoReverser().reverse(input: input, output: output) { fraction in
                    Task { @MainActor in
                        if case .working = phase { phase = .working(fraction) }
                    }
                }
                phase = .done(output)
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}
