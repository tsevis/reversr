import Foundation

enum OutputName {
    static func proposed(for input: URL) -> String { name(for: input, number: 1) }

    /// The proposed name, numbered if something in `folder` already has it.
    static func unused(for input: URL, in folder: URL) -> URL {
        var number = 1
        var url = folder.appendingPathComponent(name(for: input, number: number))
        while FileManager.default.fileExists(atPath: url.path) {
            number += 1
            url = folder.appendingPathComponent(name(for: input, number: number))
        }
        return url
    }

    private static func name(for input: URL, number: Int) -> String {
        let base = input.deletingPathExtension().lastPathComponent + "-reversed"
        return number == 1 ? "\(base).mov" : "\(base) \(number).mov"
    }
}
