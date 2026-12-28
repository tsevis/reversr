import AVFoundation

struct FrameInfo {
    let time: CMTime
    let isSync: Bool
}

struct DecodedFrame {
    let time: CMTime
    let image: CVPixelBuffer
}

/// Reads the frames of a video track, all times being on the asset's timeline.
struct FrameReader {
    let asset: AVAsset
    let track: AVAssetTrack
    let pixelFormat: OSType
    /// A damaged edit list can repeat the video endlessly.
    private static let maxFrames = 10_000_000

    /// Lists every frame in playing order without decoding any.
    func index() async throws -> [FrameInfo] {
        let segments = try await track.load(.segments)
        var frames: [FrameInfo] = []
        try read(settings: nil, from: .zero) { sample in
            guard frames.count <= Self.maxFrames else { return false }
            guard CMSampleBufferGetNumSamples(sample) > 0 else { return true }
            let isSync = Self.isSync(sample)
            frames += Self.trackTimes(of: sample.presentationTimeStamp, segments: segments)
                .map { FrameInfo(time: $0, isSync: isSync) }
            return true
        }
        guard frames.count <= Self.maxFrames else { throw ReverseError.tooLong }
        return frames.sorted { $0.time < $1.time }
    }

    /// Decodes the frames shown from `first` up to `end`, in playing order; nil means no limit.
    /// `earliest` rejects what the decoder hands over from before the range.
    func decode(from first: CMTime, earliest: CMTime?, end: CMTime?) throws -> [DecodedFrame] {
        var frames: [DecodedFrame] = []
        let settings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat]
        try read(settings: settings, from: first) { sample in
            let time = sample.presentationTimeStamp
            if let end, time >= end { return false }
            if let earliest, time < earliest { return true }
            if let image = CMSampleBufferGetImageBuffer(sample) {
                frames.append(DecodedFrame(time: time, image: image))
            }
            return true
        }
        return frames.sorted { $0.time < $1.time }
    }

    /// Hands samples to `body` until it returns false.
    private func read(settings: [String: Any]?, from start: CMTime, _ body: (CMSampleBuffer) -> Bool) throws {
        let reader = try AVAssetReader(asset: asset)
        // Open-ended, so that the last frame is never clipped.
        reader.timeRange = CMTimeRange(start: start, duration: .positiveInfinity)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ReverseError.readFailed("unsupported video format") }
        reader.add(output)
        guard reader.startReading() else { throw ReverseError.read(reader.error) }
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard body(sample) else { return }
        }
        if reader.status == .failed { throw ReverseError.read(reader.error) }
    }

    private static func isSync(_ sample: CMSampleBuffer) -> Bool {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        return !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
    }

    /// Undecoded samples carry media time; the track's edits say when, and how often, each is shown.
    private static func trackTimes(of time: CMTime, segments: [AVAssetTrackSegment]) -> [CMTime] {
        guard !segments.isEmpty else { return [time] }
        return segments
            .filter { !$0.isEmpty && $0.timeMapping.source.containsTime(time) }
            .map { CMTimeMapTimeFromRangeToRange(time, fromRange: $0.timeMapping.source, toRange: $0.timeMapping.target) }
    }
}
