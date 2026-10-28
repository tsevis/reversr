import AVFoundation

/// Reverses an audio track with bounded memory.
///
/// The track is first decoded to 16-bit interleaved PCM in a temporary file, then
/// read back from the end in chunks, each chunk's frames reversed and appended.
final class AudioReverser {
    static let framesPerChunk = 8192
    private static let maxChannels = 2

    let input: AVAssetWriterInput
    private let format: CMAudioFormatDescription
    private let sampleRate: Double
    private let channels: Int
    private let file: FileHandle
    private let fileURL: URL
    private let totalFrames: Int
    private var writtenFrames = 0
    private var isFinished = false

    var isDone: Bool { writtenFrames >= totalFrames }
    private var bytesPerFrame: Int { channels * MemoryLayout<Int16>.size }

    /// Returns nil when the asset has no audio track.
    static func make(asset: AVAsset) async throws -> AudioReverser? {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let formats = try await track.load(.formatDescriptions)
        guard let source = formats.first?.audioStreamBasicDescription else { return nil }
        return try AudioReverser(asset: asset, track: track,
                                 sampleRate: source.mSampleRate,
                                 channels: min(Int(source.mChannelsPerFrame), maxChannels))
    }

    private init(asset: AVAsset, track: AVAssetTrack, sampleRate: Double, channels: Int) throws {
        self.sampleRate = sampleRate
        self.channels = channels
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("reversr-\(UUID().uuidString).pcm")
        guard FileManager.default.createFile(atPath: fileURL.path, contents: nil) else {
            throw ReverseError.writeFailed("could not create a temporary audio file")
        }
        file = try FileHandle(forUpdating: fileURL)
        format = try Self.makeFormat(sampleRate: sampleRate, channels: channels)
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
        ])
        input.expectsMediaDataInRealTime = false
        let bytes = try Self.decode(asset: asset, track: track, into: file, pcmSettings: Self.pcmSettings(sampleRate, channels))
        totalFrames = bytes / (channels * MemoryLayout<Int16>.size)
    }

    deinit {
        try? file.close()
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Appends reversed audio until output time reaches `seconds`, or the input is busy.
    func append(upTo seconds: Double) throws {
        while !isDone, input.isReadyForMoreMediaData,
              Double(writtenFrames) / sampleRate < seconds {
            let count = min(Self.framesPerChunk, totalFrames - writtenFrames)
            let sourceStart = totalFrames - writtenFrames - count
            try file.seek(toOffset: UInt64(sourceStart * bytesPerFrame))
            let chunk = try file.read(upToCount: count * bytesPerFrame) ?? Data()
            let buffer = try makeSampleBuffer(reversedFrames(chunk), frames: count,
                                              at: CMTime(value: CMTimeValue(writtenFrames), timescale: CMTimeScale(sampleRate)))
            guard input.append(buffer) else { throw ReverseError.writeFailed("audio append failed") }
            writtenFrames += count
        }
        // Finish at once: until then the writer holds video back waiting for more audio.
        if isDone && !isFinished {
            input.markAsFinished()
            isFinished = true
        }
    }

    private func reversedFrames(_ data: Data) -> Data {
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        let frames = samples.count / channels
        var reversed = [Int16](repeating: 0, count: samples.count)
        for frame in 0..<frames {
            let source = (frames - 1 - frame) * channels
            for channel in 0..<channels {
                reversed[frame * channels + channel] = samples[source + channel]
            }
        }
        return reversed.withUnsafeBytes { Data($0) }
    }

    private func makeSampleBuffer(_ data: Data, frames: Int, at time: CMTime) throws -> CMSampleBuffer {
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: data.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard status == noErr, let block else { throw ReverseError.writeFailed("audio buffer error \(status)") }
        status = data.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
        }
        guard status == noErr else { throw ReverseError.writeFailed("audio buffer error \(status)") }
        var sample: CMSampleBuffer?
        status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: frames, presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sample)
        guard status == noErr, let sample else { throw ReverseError.writeFailed("audio sample error \(status)") }
        return sample
    }
}

private extension AudioReverser {
    static func pcmSettings(_ sampleRate: Double, _ channels: Int) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
    }

    static func makeFormat(sampleRate: Double, channels: Int) throws -> CMAudioFormatDescription {
        let bytesPerFrame = UInt32(channels * MemoryLayout<Int16>.size)
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame, mFramesPerPacket: 1, mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        guard status == noErr, let format else { throw ReverseError.writeFailed("audio format error \(status)") }
        return format
    }

    /// Decodes the whole track to PCM in `file`; returns the number of bytes written.
    static func decode(asset: AVAsset, track: AVAssetTrack, into file: FileHandle,
                       pcmSettings: [String: Any]) throws -> Int {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: pcmSettings)
        reader.add(output)
        guard reader.startReading() else {
            throw ReverseError.readFailed(reader.error?.localizedDescription ?? "unknown error")
        }
        var total = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var data = Data(count: length)
            let status = data.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
            }
            guard status == noErr else { throw ReverseError.readFailed("audio decode error \(status)") }
            try file.write(contentsOf: data)
            total += length
        }
        if reader.status == .failed {
            throw ReverseError.readFailed(reader.error?.localizedDescription ?? "unknown error")
        }
        return total
    }
}
