import Foundation
import UniformTypeIdentifiers

enum DroppedFiles {
    /// Collects the dropped files, in order and without repeats; ones that cannot be read are left out.
    @MainActor
    static func load(_ providers: [NSItemProvider], then use: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let found = Found()
        // All asked for at once: a provider answers only for as long as the drop is recent.
        for (index, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                DispatchQueue.main.async {
                    found.urls[index] = url
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            MainActor.assumeIsolated {
                let ordered = found.urls.sorted { $0.key < $1.key }.map(\.value)
                use(ordered.reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
            }
        }
    }

    static func isMovie(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
        return type?.conforms(to: .movie) ?? false
    }

    /// Touched only on the main queue.
    private final class Found: @unchecked Sendable {
        var urls: [Int: URL] = [:]
    }
}
