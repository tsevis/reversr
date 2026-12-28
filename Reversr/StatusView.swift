import AppKit
import SwiftUI

/// What is going on under the drop zone: nothing yet, the work under way, or how it went.
struct StatusView: View {
    @ObservedObject var model: ReverseModel

    var body: some View {
        VStack(spacing: 12) {
            if model.isWorking {
                HStack(alignment: .bottom) {
                    ProgressView(value: model.progress) { Text(workingTitle) }
                    Button("Cancel", action: model.cancel)
                        .keyboardShortcut(.cancelAction)
                        .disabled(model.isCancelling)
                }
            } else if let notice = model.notice {
                Label(notice, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else if model.items.isEmpty {
                Text("Plays videos, and their sound, from the end to the start.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                summary
            }
            if model.items.count > 1 { list }
        }
    }

    private var workingTitle: String {
        if model.isCancelling { return "Cancelling…" }
        guard model.items.count > 1 else { return "Reversing…" }
        let finished = model.items.filter { $0.progress >= 1 }.count
        return "Reversing \(min(finished + 1, model.items.count)) of \(model.items.count)…"
    }

    @ViewBuilder private var summary: some View {
        HStack {
            if model.items.count == 1, let item = model.items.first {
                ItemLabel(item: item)
            } else {
                Text("\(model.outputs.count) of \(model.items.count) reversed").font(.headline)
            }
            if !model.outputs.isEmpty {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(model.outputs) }
            }
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(model.items) { ItemLabel(item: $0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ItemLabel: View {
    let item: ReverseItem

    var body: some View {
        switch item.state {
        case .waiting:
            Label(name, systemImage: "clock").foregroundStyle(.secondary)
        case .working(let fraction):
            HStack {
                Label(name, systemImage: "backward.fill")
                Spacer()
                ProgressView(value: fraction).frame(width: 120)
            }
        case .done(let url):
            Label(url.lastPathComponent, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let why):
            Label("\(name): \(why)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .cancelled:
            Label("\(name): cancelled", systemImage: "xmark.circle").foregroundStyle(.secondary)
        }
    }

    private var name: String { item.input.lastPathComponent }
}
