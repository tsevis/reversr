import AVFoundation

/// Reverses an audio track with bounded memory.
///
/// The track is first decoded to 16-bit PCM in a temporary file that spans the whole movie,
/// silence included, then read back from the end in chunks.
///
/// Unchecked: it is made in one task and then used by one other, never by both at once.
final class AudioReverser: @unchecked Sendable {
    private static let framesPerChunk = 8192
    private static let maxChannels = 2
    /// Generous for stereo AAC; only used to estimate the size of the result.
    static let maxBitsPerSecond = 320_000.0
    /// What the AAC encoder accepts; it raises an exception on any other rate.
    private static let sampleRates: Set<Double> = [8000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000]
    private static let fallbackSampleRate = 48_000.0

    let input: AVAssetWriterInput
    private let format: CMAudioFormatDescription
    private let pcm: PCMFile
    private var writtenFrames = 0
    private var isFinished = false

    var isDone: Bool { writtenFrames >= pcm.frames }

    /// Returns nil when there is no sound.
    static func make(asset: AVAsset, track: AVAssetTrack?, length: CMTime) async throws -> AudioReverser? {
        guard let track,
              let source = try await track.load(.formatDescriptions).first?.audioStreamBasicDescription else { return nil }
        let rate = sampleRates.contains(source.mSampleRate) ? source.mSampleRate : fallbackSampleRate
        let channels = min(max(1, Int(source.mChannelsPerFrame)), maxChannels)
        return try AudioReverser(pcm: PCMFile(asset: asset, track: track, sampleRate: rate, channels: channels, length: length))
    }

    private init(pcm: PCMFile) throws {
        self.pcm = pcm
        let bytesPerFrame = UInt32(pcm.bytesPerFrame)
        format = try CMAudioFormatDescription(audioStreamBasicDescription: AudioStreamBasicDescription(
            mSampleRate: pcm.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame, mFramesPerPacket: 1, mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: UInt32(pcm.channels), mBitsPerChannel: 16, mReserved: 0))
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: pcm.sampleRate,
            AVNumberOfChannelsKey: pcm.channels,
        ])
        input.expectsMediaDataInRealTime = false
    }

    /// Appends reversed audio until it is all written or the input is busy.
    func appendWhileReady(to writer: AVAssetWriter) throws {
        while !isDone, input.isReadyForMoreMediaData {
            let count = min(Self.framesPerChunk, pcm.frames - writtenFrames)
            let samples = try pcm.reversed(from: pcm.frames - writtenFrames - count, count: count)
            guard input.append(try sampleBuffer(samples, frames: count)) else {
                throw ReverseError.writeFailed("the sound was refused")
            }
            writtenFrames += count
        }
        // Finish at once: until then the writer holds video back waiting for more audio.
        if isDone && !isFinished {
            guard writer.status == .writing else { throw ReverseError.write(writer.error) }
            input.markAsFinished()
            isFinished = true
        }
    }

    private func sampleBuffer(_ samples: [Int16], frames: Int) throws -> CMSampleBuffer {
        let block = try CMBlockBuffer(length: samples.count * MemoryLayout<Int16>.size)
        try samples.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        return try CMSampleBuffer(
            dataBuffer: block, formatDescription: format, numSamples: frames,
            presentationTimeStamp: CMTime(value: CMTimeValue(writtenFrames), timescale: CMTimeScale(pcm.sampleRate)),
            packetDescriptions: [])
    }
}

/// The sound track as interleaved 16-bit PCM, frame n being the sound at n / sampleRate.
/// The file has no name on disk once opened, so nothing is left behind even after a crash.
private final class PCMFile {
    let sampleRate: Double
    let channels: Int
    let frames: Int
    private let file: FileHandle

    var bytesPerFrame: Int { channels * MemoryLayout<Int16>.size }

    init(asset: AVAsset, track: AVAssetTrack, sampleRate: Double, channels: Int, length: CMTime) throws {
        self.sampleRate = sampleRate
        self.channels = channels
        frames = Int((length.seconds * sampleRate).rounded())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reversr-\(UUID().uuidString).pcm")
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw ReverseError.writeFailed("could not create a temporary audio file")
        }
        defer { try? FileManager.default.removeItem(at: url) }
        file = try FileHandle(forUpdating: url)
        // Whatever is not written below reads as zeros: silence.
        try file.truncate(atOffset: UInt64(frames * bytesPerFrame))
        try decode(asset: asset, track: track)
    }

    deinit { try? file.close() }

    func reversed(from start: Int, count: Int) throws -> [Int16] {
        try file.seek(toOffset: UInt64(start * bytesPerFrame))
        guard let data = try file.read(upToCount: count * bytesPerFrame), data.count == count * bytesPerFrame else {
            throw ReverseError.readFailed("the temporary audio file is incomplete")
        }
        return data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            return [Int16](unsafeUninitializedCapacity: samples.count) { target, initialized in
                for frame in 0..<count {
                    for channel in 0..<channels {
                        target[frame * channels + channel] = samples[(count - 1 - frame) * channels + channel]
                    }
                }
                initialized = samples.count
            }
        }
    }

    private func decode(asset: AVAsset, track: AVAssetTrack) throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ReverseError.readFailed("unsupported audio format") }
        reader.add(output)
        guard reader.startReading() else { throw ReverseError.read(reader.error) }
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            try write(try block.dataBytes(), at: sample.presentationTimeStamp)
        }
        if reader.status == .failed { throw ReverseError.read(reader.error) }
    }

    /// Writes the part of `data` that falls inside the movie.
    private func write(_ data: Data, at time: CMTime) throws {
        // Compared before converting: a damaged file's times may not fit an Int.
        let movie = -Double(data.count)...Double(frames)
        guard time.isNumeric, movie.contains(time.seconds * sampleRate) else { return }
        let start = Int((time.seconds * sampleRate).rounded())
        let skipped = max(0, -start)
        let count = min(data.count / bytesPerFrame, frames - start) - skipped
        guard count > 0 else { return }
        try file.seek(toOffset: UInt64((start + skipped) * bytesPerFrame))
        try file.write(contentsOf: data.dropFirst(skipped * bytesPerFrame).prefix(count * bytesPerFrame))
    }
}
