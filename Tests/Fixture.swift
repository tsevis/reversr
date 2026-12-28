import AVFoundation

/// Small movies made on the spot, so no media lives in the repository.
enum Fixture {
    static let size = 128
    private static let timescale: CMTimeScale = 600

    struct Sound {
        var sampleRate = 48_000.0
        var duration: Double
        /// The tone sounds from the start of the track until here; silence follows.
        var toneEnd: Double
    }

    static func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reversr-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// One frame per entry of `times`, each brighter than the last.
    static func movie(at url: URL, times: [Double], end: Double, tenBit: Bool = false, sound: Sound? = nil) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings: [String: Any] = [
            AVVideoCodecKey: tenBit ? AVVideoCodecType.hevc : .h264, AVVideoWidthKey: size, AVVideoHeightKey: size,
        ]
        if tenBit {
            settings[AVVideoCompressionPropertiesKey] = [AVVideoProfileLevelKey: "HEVC_Main10_AutoLevel"]
        }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)
        let audio = sound.map { _ in AVAssetWriterInput(mediaType: .audio, outputSettings: nil) }
        if let audio { writer.add(audio) }
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        if let sound, let audio {
            audio.append(try tone(sound))
            audio.markAsFinished()
        }
        for (index, time) in times.enumerated() {
            while !video.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            let level = 40 + 180 * index / max(1, times.count - 1)
            adaptor.append(try grey(level, tenBit: tenBit),
                           withPresentationTime: CMTime(seconds: time, preferredTimescale: timescale))
        }
        video.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: end, preferredTimescale: timescale))
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    /// Every frame's time and mean brightness.
    static func frames(of url: URL) async throws -> [(time: Double, level: Int)] {
        let asset = AVURLAsset(url: url)
        let output = AVAssetReaderTrackOutput(
            track: try await asset.loadTracks(withMediaType: .video)[0],
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        return try samples(of: asset, output).compactMap { sample in
            guard let image = CMSampleBufferGetImageBuffer(sample) else { return nil }
            CVPixelBufferLockBaseAddress(image, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            let row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
            let luma = CVPixelBufferGetBaseAddressOfPlane(image, 0)!.assumingMemoryBound(to: UInt8.self)
            return (sample.presentationTimeStamp.seconds, Int(luma[row * size / 2 + size / 2]))
        }
    }

    /// The first and last moments at which the sound track is loud.
    static func loudSpan(of url: URL) async throws -> ClosedRange<Double>? {
        let asset = AVURLAsset(url: url)
        let output = AVAssetReaderTrackOutput(
            track: try await asset.loadTracks(withMediaType: .audio)[0],
            outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                             AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                             AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48_000])
        var loud: [Double] = []
        for sample in try samples(of: asset, output) {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let values = try block.dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            for (index, value) in values.enumerated() where abs(Int(value)) > 4000 {
                loud.append(sample.presentationTimeStamp.seconds + Double(index) / 48_000)
            }
        }
        guard let first = loud.first, let last = loud.last else { return nil }
        return first...last
    }

    private static func samples(of asset: AVAsset, _ output: AVAssetReaderTrackOutput) throws -> [CMSampleBuffer] {
        let reader = try AVAssetReader(asset: asset)
        reader.add(output)
        reader.startReading()
        var result: [CMSampleBuffer] = []
        while let sample = output.copyNextSampleBuffer() { result.append(sample) }
        if let error = reader.error { throw error }
        return result
    }

    private static func grey(_ level: Int, tenBit: Bool) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        let format = tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        CVPixelBufferCreate(nil, size, size, format,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        guard let buffer = made else { throw CocoaError(.featureUnsupported) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for (plane, value) in [(0, level), (1, 128)] {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!
            let bytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane)
            if tenBit {
                base.assumingMemoryBound(to: UInt16.self).update(repeating: UInt16(value << 8), count: bytes / 2)
            } else {
                memset(base, Int32(value), bytes)
            }
        }
        return buffer
    }

    private static func tone(_ sound: Sound) throws -> CMSampleBuffer {
        let count = Int(sound.duration * sound.sampleRate)
        let samples = (0..<count).map { index -> Int16 in
            let time = Double(index) / sound.sampleRate
            return time < sound.toneEnd ? Int16(16_000 * sin(2 * .pi * 1000 * time)) : 0
        }
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: AudioStreamBasicDescription(
            mSampleRate: sound.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0))
        let block = try CMBlockBuffer(length: count * 2)
        try samples.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        return try CMSampleBuffer(dataBuffer: block, formatDescription: format, numSamples: count,
                                  presentationTimeStamp: .zero, packetDescriptions: [])
    }
}
