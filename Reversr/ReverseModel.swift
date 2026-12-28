import Foundation
import os

/// One video of a batch, and how it is going.
struct ReverseItem: Identifiable {
    enum State {
        case waiting
        case working(Double)
        case done(URL)
        case failed(String)
        case cancelled
    }

    let id: UUID
    let input: URL
    let state: State

    init(input: URL, state: State = .waiting) {
        (id, self.input, self.state) = (UUID(), input, state)
    }

    func with(_ state: State) -> ReverseItem { ReverseItem(id: id, input: input, state: state) }

    private init(id: UUID, input: URL, state: State) {
        (self.id, self.input, self.state) = (id, input, state)
    }

    /// How much of this video's work is behind us; one that failed counts as finished.
    var progress: Double {
        switch state {
        case .waiting: return 0
        case .working(let fraction): return fraction
        case .done, .failed, .cancelled: return 1
        }
    }

    var output: URL? {
        if case .done(let url) = state { return url }
        return nil
    }
}

/// The videos being reversed, one after the other.
@MainActor
final class ReverseModel: ObservableObject {
    enum Destination {
        /// The exact file the user named, and agreed to replace if it was there.
        case file(URL)
        /// Names are made up here, so nothing that is already in the folder is replaced.
        case folder(URL)
    }

    private static let log = Logger(subsystem: "com.tsevis.reversr", category: "reverse")

    @Published private(set) var items: [ReverseItem] = []
    @Published private(set) var isWorking = false
    @Published private(set) var isCancelling = false
    /// Why nothing was started.
    @Published private(set) var notice: String?
    private var task: Task<Void, Never>?

    var progress: Double {
        items.isEmpty ? 0 : items.map(\.progress).reduce(0, +) / Double(items.count)
    }

    var outputs: [URL] { items.compactMap(\.output) }

    /// Reverses `inputs` in order; `rejected` are listed with them as files that are not videos.
    func start(_ inputs: [URL], rejected: [URL] = [], to destination: Destination) {
        guard !isWorking, !inputs.isEmpty else { return }
        notice = nil
        items = inputs.map { ReverseItem(input: $0) }
            + rejected.map { ReverseItem(input: $0, state: .failed("This is not a video.")) }
        isWorking = true
        task = Task {
            // Keeps the Mac awake, and the app at full speed when it is in the background.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Reversing videos")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            for item in items {
                guard case .waiting = item.state else { continue }
                set(.working(0), for: item.id)
                set(await outcome(of: item, destination), for: item.id)
            }
            isWorking = false
            isCancelling = false
        }
    }

    /// Stops the video under way and the ones waiting; those already done are kept.
    func cancel() {
        guard isWorking else { return }
        isCancelling = true
        task?.cancel()
    }

    func cancelAndWait() async {
        cancel()
        await task?.value
    }

    func reject(_ message: String) {
        guard !isWorking else { return }
        items = []
        notice = message
    }

    private func outcome(of item: ReverseItem, _ destination: Destination) async -> ReverseItem.State {
        let id = item.id
        do {
            try Task.checkCancellation()
            let output: URL
            var replacing = false
            switch destination {
            case .file(let url): (output, replacing) = (url, true)
            case .folder(let folder): output = OutputName.unused(for: item.input, in: folder)
            }
            try await VideoReverser().reverse(input: item.input, output: output, replacing: replacing) { fraction in
                Task { @MainActor in self.advance(id, to: fraction) }
            }
            return .done(output)
        } catch is CancellationError {
            return .cancelled
        } catch {
            Self.log.error("Reversing failed: \(String(describing: error), privacy: .private)")
            return .failed(error.localizedDescription)
        }
    }

    private func set(_ state: ReverseItem.State, for id: UUID) {
        items = items.map { $0.id == id ? $0.with(state) : $0 }
    }

    private func advance(_ id: UUID, to fraction: Double) {
        guard let item = items.first(where: { $0.id == id }), case .working(let current) = item.state,
              fraction > current else { return }
        set(.working(fraction), for: id)
    }
}
