import AVFoundation

/// Reverses a video file, end to start, with its audio reversed too.
///
/// Frames are decoded in runs walking backwards from the end, each run while the one before it
/// is being encoded, so memory stays bounded whatever the video's length. The whole timeline is
/// mirrored: a frame shown from a to b in a source of length T is shown from T-b to T-a, which
/// keeps uneven frame timing, and the sound, where they belong.
struct VideoReverser {
    private static let framesPerProgressReport = 8
    /// Longer than any real video; damaged files claim anything.
    private static let maxSeconds = 48.0 * 3600

    /// With `replacing` false, a file that already is at `output` makes this fail.
    func reverse(input: URL, output: URL, replacing: Bool = true,
                 progress: @escaping @Sendable (Double) -> Void) async throws {
        let destination = try SafeOutput(destination: output, input: input, replacing: replacing)
        defer { destination.cleanUp() }

        let asset = AVURLAsset(url: input, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        if try await asset.load(.hasProtectedContent) { throw ReverseError.protected }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ReverseError.noVideoTrack }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let format = try await OutputFormat.matching(track)

        let videoEnd = try await track.load(.timeRange).end
        let audioEnd = try await audioTrack?.load(.timeRange).end
        let end = max(videoEnd, audioEnd ?? .zero)
        guard end.isNumeric, end > .zero else { throw ReverseError.readFailed("the video has no length") }
        guard end.seconds <= Self.maxSeconds else { throw ReverseError.tooLong }
        let bitsPerSecond = format.bitsPerSecond + (audioTrack == nil ? 0 : AudioReverser.maxBitsPerSecond)
        try destination.requireSpace(Int64(bitsPerSecond / 8 * end.seconds))

        let reader = FrameReader(asset: asset, track: track, pixelFormat: format.pixelFormat)
        async let decodedAudio = AudioReverser.make(asset: asset, track: audioTrack, length: end)
        let index = try await reader.index()
        guard !index.isEmpty else { throw ReverseError.readFailed("no frames found") }
        let audio = try await decodedAudio

        let session = try WriterSession(url: destination.temporaryURL, format: format, audio: audio, length: end)
        do {
            try await encode(index, reader: reader, format: format, session: session, progress: progress)
            try await session.finish()
            try Task.checkCancellation()
        } catch {
            session.cancel()
            throw error
        }
        try destination.commit()
    }

    private func encode(_ index: [FrameInfo], reader: FrameReader, format: OutputFormat,
                        session: WriterSession, progress: @Sendable (Double) -> Void) async throws {
        let chunks = Array(ChunkPlan.chunks(isSync: index.map(\.isSync),
                                            maxFrames: ChunkPlan.maxFrames(bytesPerFrame: format.bytesPerFrame)).reversed())
        func startDecoding(_ position: Int) -> Task<[DecodedFrame], Error>? {
            guard chunks.indices.contains(position) else { return nil }
            let chunk = chunks[position]
            return Task.detached(priority: .userInitiated) {
                try reader.decode(from: index[chunk.lowerBound].time,
                                  earliest: Self.boundary(before: chunk.lowerBound, in: index),
                                  end: Self.boundary(before: chunk.upperBound, in: index))
            }
        }

        var decoding = startDecoding(0)
        defer { decoding?.cancel() }
        var written = 0
        for position in chunks.indices {
            guard let current = decoding else { break }
            let frames = try await withTaskCancellationHandler { try await current.value } onCancel: { current.cancel() }
            decoding = startDecoding(position + 1)
            for frame in frames.reversed() {
                try await session.append(frame)
                written += 1
                if written.isMultiple(of: Self.framesPerProgressReport) {
                    progress(min(1, Double(written) / Double(index.count)))
                }
            }
        }
        guard written > 0 else { throw ReverseError.readFailed("no frame could be decoded") }
        progress(1)
    }

    /// Halfway between two frames: decoded times can differ from indexed ones by a rounding,
    /// and a frame must not fall into two runs, or into none.
    private static func boundary(before position: Int, in index: [FrameInfo]) -> CMTime? {
        guard position > 0, position < index.count else { return nil }
        let (left, right) = (index[position - 1].time, index[position].time)
        return left + CMTimeMultiplyByRatio(right - left, multiplier: 1, divisor: 2)
    }
}

/// The file being written: frames arrive last to first and take their mirrored times.
private final class WriterSession {
    private static let pollInterval: UInt64 = 1_000_000

    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audio: AudioReverser?
    private let length: CMTime
    /// Source time of the frame written last, which is when the next one stops being shown.
    private var previous: CMTime?

    init(url: URL, format: OutputFormat, audio: AudioReverser?, length: CMTime) throws {
        self.audio = audio
        self.length = length
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // Checked first: an input made with settings the writer refuses raises an exception.
        guard writer.canApply(outputSettings: format.settings, forMediaType: .video) else {
            throw ReverseError.writeFailed("unsupported picture format")
        }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: format.settings)
        video.transform = format.transform
        video.expectsMediaDataInRealTime = false
        if format.timescale > 0 { video.mediaTimeScale = format.timescale }
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        for input in [video, audio?.input].compactMap({ $0 }) {
            guard writer.canAdd(input) else { throw ReverseError.writeFailed("unsupported output format") }
            writer.add(input)
        }
        guard writer.startWriting() else { throw ReverseError.write(writer.error) }
        writer.startSession(atSourceTime: .zero)
    }

    func append(_ frame: DecodedFrame) async throws {
        if let previous, frame.time >= previous { return }
        let time = previous.map { length - $0 } ?? .zero
        try await waitUntilReady(video)
        guard adaptor.append(frame.image, withPresentationTime: time) else { throw ReverseError.write(writer.error) }
        previous = frame.time
    }

    func finish() async throws {
        try requireWriting()
        video.markAsFinished()
        if let audio {
            while !audio.isDone { try await waitUntilReady(audio.input) }
        }
        try requireWriting()
        writer.endSession(atSourceTime: length)
        await writer.finishWriting()
        guard writer.status == .completed else { throw ReverseError.write(writer.error) }
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
    }

    /// Feeds the sound while waiting: the writer interleaves its tracks, and holds one back
    /// until the other catches up.
    private func waitUntilReady(_ input: AVAssetWriterInput) async throws {
        try Task.checkCancellation()
        try requireWriting()
        try audio?.appendWhileReady(to: writer)
        while !input.isReadyForMoreMediaData, audio?.isDone != true || input !== audio?.input {
            try await Task.sleep(nanoseconds: Self.pollInterval)
            try requireWriting()
            try audio?.appendWhileReady(to: writer)
        }
    }

    /// A writer that has failed raises an exception on calls that are otherwise harmless.
    private func requireWriting() throws {
        guard writer.status == .writing else { throw ReverseError.write(writer.error) }
    }
}
