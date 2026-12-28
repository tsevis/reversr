import Foundation

/// Splits a video into runs of frames that are decoded together.
enum ChunkPlan {
    /// Memory for one run of decoded frames; two are alive at a time.
    private static let bytesPerChunk = min(1 << 30, Int(clamping: ProcessInfo.processInfo.physicalMemory / 16))
    private static let frameLimits = 8...240

    static func maxFrames(bytesPerFrame: Int) -> Int {
        min(max(bytesPerChunk / max(1, bytesPerFrame), frameLimits.lowerBound), frameLimits.upperBound)
    }

    /// Runs in playing order, none longer than `maxFrames`. A run starts at a keyframe wherever
    /// it can: decoding always starts at one, so any other start decodes frames only to drop them.
    static func chunks(isSync: [Bool], maxFrames: Int) -> [Range<Int>] {
        var chunks: [Range<Int>] = []
        var start = 0
        while start < isSync.count {
            let limit = min(start + maxFrames, isSync.count)
            var end = limit
            if limit < isSync.count, let sync = (start + 1...limit).last(where: { isSync[$0] }) { end = sync }
            chunks.append(start..<end)
            start = end
        }
        return chunks
    }
}
