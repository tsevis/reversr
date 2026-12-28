import Foundation

enum ReverseError: LocalizedError {
    case noVideoTrack
    case protected
    case sameFile
    case tooLong
    case diskFull(needed: Int64)
    case readFailed(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "This file has no video track."
        case .protected: return "This video is copy-protected and cannot be reversed."
        case .sameFile: return "Choose another name: saving here would replace the original video."
        case .tooLong: return "This video is damaged, or too long to be reversed."
        case .diskFull(let needed):
            let size = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
            return "Not enough free space: the reversed video needs about \(size)."
        case .readFailed(let why): return "Could not read the video: \(why)"
        case .writeFailed(let why): return "Could not write the reversed video: \(why)"
        }
    }

    static func read(_ error: Error?) -> ReverseError { .readFailed(error?.localizedDescription ?? "unknown error") }
    static func write(_ error: Error?) -> ReverseError { .writeFailed(error?.localizedDescription ?? "unknown error") }
}
