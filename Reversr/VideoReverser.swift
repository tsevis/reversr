import AVFoundation

enum ReverseError: LocalizedError {
    case noVideoTrack
    case readFailed(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "This file has no video track."
        case .readFailed(let why): return "Could not read the video: \(why)"
        case .writeFailed(let why): return "Could not write the reversed video: \(why)"
        }
    }
}

/// Reverses a video file, end to start, with its audio reversed too.
///
/// Frames are decoded in small chunks walking backwards from the end, so memory
/// stays bounded regardless of the video's length. Output frame k is given the
/// timestamp of source frame k, which preserves the original frame timing.
struct VideoReverser {
    static let framesPerChunk = 24
    private static let pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

    func reverse(input: URL, output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: input)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ReverseError.noVideoTrack
        }
        let times = try await frameTimes(asset: asset, track: track)
        guard !times.isEmpty else { throw ReverseError.readFailed("no frames found") }

        let audio = try await AudioReverser.make(asset: asset)
        let (writer, adaptor) = try await makeWriter(output: output, track: track, audioInput: audio?.input)
        let reversedTimes = Array(times.reversed())
        var written = 0

        for chunkEnd in stride(from: times.count, to: 0, by: -Self.framesPerChunk) {
            let chunkStart = max(0, chunkEnd - Self.framesPerChunk)
            let frames = try decodeFrames(asset: asset, track: track,
                                          from: times[chunkStart], to: times[chunkEnd - 1])
            for buffer in frames.reversed() where written < reversedTimes.count {
                // Output frame k takes source frame k's timestamp.
                let time = CMTimeSubtract(times[written], times[0])
                try await waitUntilReady(adaptor.assetWriterInput, writer: writer) {
                    try audio?.append(upTo: .infinity)
                }
                guard adaptor.append(buffer, withPresentationTime: time) else {
                    throw ReverseError.writeFailed(writer.error?.localizedDescription ?? "append failed")
                }
                written += 1
            }
            progress(Double(written) / Double(times.count))
        }

        adaptor.assetWriterInput.markAsFinished()
        if let audio {
            while !audio.isDone {
                try await waitUntilReady(audio.input, writer: writer) {}
                try audio.append(upTo: .infinity)
            }
        }
        await writer.finishWriting()
        if writer.status != .completed {
            throw ReverseError.writeFailed(writer.error?.localizedDescription ?? "unknown error")
        }
    }

    /// Reads every frame's presentation time without decoding (passthrough).
    private func frameTimes(asset: AVAsset, track: AVAssetTrack) async throws -> [CMTime] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw ReverseError.readFailed(reader.error?.localizedDescription ?? "unknown error")
        }
        var times: [CMTime] = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 {
                times.append(CMSampleBufferGetPresentationTimeStamp(sample))
            }
        }
        if reader.status == .failed {
            throw ReverseError.readFailed(reader.error?.localizedDescription ?? "unknown error")
        }
        // Passthrough reports media time; decoding reports edit-list (track) time.
        let segments = try await track.load(.segments)
        return times
            .compactMap { trackTime(forMediaTime: $0, segments: segments) }
            .sorted { CMTimeCompare($0, $1) < 0 }
    }

    /// Maps a media timestamp through the track's edit list; nil if no edit shows it.
    private func trackTime(forMediaTime time: CMTime, segments: [AVAssetTrackSegment]) -> CMTime? {
        guard !segments.isEmpty else { return time }
        for segment in segments where !segment.isEmpty {
            let mapping = segment.timeMapping
            if mapping.source.containsTime(time) {
                return CMTimeAdd(mapping.target.start, CMTimeSubtract(time, mapping.source.start))
            }
        }
        return nil
    }

    /// Decodes the frames whose timestamps fall within [first, last], in display order.
    private func decodeFrames(asset: AVAsset, track: AVAssetTrack,
                              from first: CMTime, to last: CMTime) throws -> [CVPixelBuffer] {
        let reader = try AVAssetReader(asset: asset)
        // Open-ended so the final frame is never clipped; reading stops once past `last`.
        reader.timeRange = CMTimeRange(start: first, duration: .positiveInfinity)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: Self.pixelFormat,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw ReverseError.readFailed(reader.error?.localizedDescription ?? "unknown error")
        }
        var frames: [(CMTime, CVPixelBuffer)] = []
        while let sample = output.copyNextSampleBuffer() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            if CMTimeCompare(time, last) > 0 {
                reader.cancelReading()
                break
            }
            guard CMTimeCompare(time, first) >= 0,
                  let image = CMSampleBufferGetImageBuffer(sample) else { continue }
            frames.append((time, image))
        }
        if reader.status == .failed {
            throw ReverseError.readFailed(reader.error?.localizedDescription ?? "unknown error")
        }
        return frames.sorted { CMTimeCompare($0.0, $1.0) < 0 }.map(\.1)
    }

    /// Waits for `input`, running `feedOthers` meanwhile: the writer interleaves tracks
    /// and holds one input back until the others catch up.
    private func waitUntilReady(_ input: AVAssetWriterInput, writer: AVAssetWriter,
                                feedOthers: () throws -> Void) async throws {
        try feedOthers()
        while !input.isReadyForMoreMediaData {
            try feedOthers()
            if writer.status == .failed {
                throw ReverseError.writeFailed(writer.error?.localizedDescription ?? "unknown error")
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}
