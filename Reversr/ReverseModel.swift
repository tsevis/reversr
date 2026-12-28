import Foundation
import os

/// The one reversal that can be under way, and how it is going.
@MainActor
final class ReverseModel: ObservableObject {
    enum Phase {
        case idle
        case working(Double)
        case cancelling
        case done(URL)
        case failed(String)
    }

    private static let log = Logger(subsystem: "com.tsevis.reversr", category: "reverse")

    @Published private(set) var phase = Phase.idle
    private var task: Task<Void, Never>?

    var isWorking: Bool {
        switch phase {
        case .working, .cancelling: return true
        case .idle, .done, .failed: return false
        }
    }

    func start(input: URL, output: URL) {
        guard !isWorking else { return }
        phase = .working(0)
        task = Task {
            // Keeps the Mac awake, and the app at full speed when it is in the background.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Reversing a video")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            phase = await outcome(input: input, output: output)
        }
    }

    func cancel() {
        guard case .working = phase else { return }
        phase = .cancelling
        task?.cancel()
    }

    func cancelAndWait() async {
        cancel()
        await task?.value
    }

    func reject(_ message: String) {
        guard !isWorking else { return }
        phase = .failed(message)
    }

    private func outcome(input: URL, output: URL) async -> Phase {
        do {
            try await VideoReverser().reverse(input: input, output: output) { fraction in
                Task { @MainActor in self.advance(to: fraction) }
            }
            return .done(output)
        } catch is CancellationError {
            return .idle
        } catch {
            Self.log.error("Reversing failed: \(String(describing: error), privacy: .private)")
            return .failed(error.localizedDescription)
        }
    }

    private func advance(to fraction: Double) {
        if case .working(let current) = phase, fraction > current { phase = .working(fraction) }
    }
}
