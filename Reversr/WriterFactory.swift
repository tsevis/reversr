import AVFoundation

extension VideoReverser {
    static let minBitsPerPixelPerSecond = 4.0

    /// Builds a writer that matches the source's size, orientation, codec and bitrate.
    func makeWriter(output: URL, track: AVAssetTrack, audioInput: AVAssetWriterInput?) async throws
        -> (AVAssetWriter, AVAssetWriterInputPixelBufferAdaptor) {
        let (size, transform, dataRate, formats) = try await track.load(
            .naturalSize, .preferredTransform, .estimatedDataRate, .formatDescriptions)

        try? FileManager.default.removeItem(at: output)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)

        let isHEVC = formats.first.map { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_HEVC } ?? false
        var settings: [String: Any] = [
            AVVideoCodecKey: isHEVC ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ]
        // Match the source bitrate, but never starve the encoder on low-bitrate sources.
        let floorRate = size.width * size.height * Self.minBitsPerPixelPerSecond
        settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: Int(max(Double(dataRate), floorRate))]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)

        guard writer.canAdd(input) else { throw ReverseError.writeFailed("unsupported output settings") }
        writer.add(input)
        if let audioInput {
            guard writer.canAdd(audioInput) else { throw ReverseError.writeFailed("unsupported audio format") }
            writer.add(audioInput)
        }
        guard writer.startWriting() else {
            throw ReverseError.writeFailed(writer.error?.localizedDescription ?? "unknown error")
        }
        writer.startSession(atSourceTime: .zero)
        return (writer, adaptor)
    }
}
