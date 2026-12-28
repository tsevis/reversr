import Foundation

/// A file written out of sight, on the destination's volume, and moved into place only when
/// complete: a failed or cancelled run leaves whatever was at the destination as it was.
struct SafeOutput {
    let temporaryURL: URL
    private let destination: URL
    private let replacing: Bool
    private let directory: URL

    init(destination: URL, input: URL, replacing: Bool) throws {
        guard !Self.isSameFile(destination, input) else { throw ReverseError.sameFile }
        self.destination = destination
        self.replacing = replacing
        directory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                appropriateFor: destination, create: true)
        temporaryURL = directory.appendingPathComponent("reversed.mov")
    }

    func commit() throws {
        if replacing, FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporaryURL)
        } else {
            // Fails if something has appeared there meanwhile.
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
        }
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Volumes that do not report their free space are let through.
    func requireSpace(_ needed: Int64) throws {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        guard let free = values?.volumeAvailableCapacity, free > 0 else { return }
        if Int64(free) < needed { throw ReverseError.diskFull(needed: needed) }
    }

    /// Compares the files themselves, so links and letter case do not hide a match.
    private static func isSameFile(_ first: URL, _ second: URL) -> Bool {
        let (a, b) = (first.resolvingSymlinksInPath(), second.resolvingSymlinksInPath())
        if a.path == b.path { return true }
        func identity(_ url: URL) -> (any NSObjectProtocol)? {
            try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        }
        guard let idA = identity(a), let idB = identity(b) else { return false }
        return idA.isEqual(idB)
    }
}
