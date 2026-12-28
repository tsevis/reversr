import AVFoundation
import VideoToolbox

/// How the reversed picture is encoded: as close to the source as the Mac's encoders allow.
struct OutputFormat {
    private static let minBitsPerPixelPerSecond = 4.0
    /// Hardware H.264 encoders stop here; HEVC goes on.
    private static let maxH264Side = 4096
    private static let proRes: Set<String> = ["apco", "apcs", "apcn", "apch", "ap4h", "ap4x"]
    private static let proRes4444: Set<String> = ["ap4h", "ap4x"]

    let settings: [String: Any]
    let transform: CGAffineTransform
    let pixelFormat: OSType
    let timescale: CMTimeScale
    let bitsPerSecond: Double
    let bytesPerFrame: Int

    static func matching(_ track: AVAssetTrack) async throws -> OutputFormat {
        let (size, transform, dataRate, timescale) = try await track.load(
            .naturalSize, .preferredTransform, .estimatedDataRate, .naturalTimeScale)
        let (formats, characteristics) = try await track.load(.formatDescriptions, .mediaCharacteristics)
        guard let format = formats.first, size.width >= 1, size.height >= 1 else {
            throw ReverseError.readFailed("the picture has no size")
        }
        // 4:2:0 encoders need even sides.
        let width = max(2, Int(size.width.rounded()) / 2 * 2)
        let height = max(2, Int(size.height.rounded()) / 2 * 2)
        let source = fourCC(CMFormatDescriptionGetMediaSubType(format))
        let isDeep = bitDepth(format) > 8 || characteristics.contains(.containsHDRVideo)

        var settings: [String: Any] = [AVVideoWidthKey: width, AVVideoHeightKey: height]
        settings[AVVideoColorPropertiesKey] = colorProperties(format)
        let pixelFormat: OSType
        var rate = Double(dataRate)
        if proRes.contains(source) {
            settings[AVVideoCodecKey] = AVVideoCodecType(rawValue: source)
            pixelFormat = proRes4444.contains(source)
                ? kCVPixelFormatType_4444AYpCbCr16 : kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
        } else {
            let isHEVC = isDeep || ["hvc1", "hev1", "dvh1", "dvhe", "muxa"].contains(source) || max(width, height) > maxH264Side
            // Match the source, but never starve the encoder on a low-bitrate one.
            rate = max(rate, Double(width * height) * minBitsPerPixelPerSecond)
            var compression: [String: Any] = [AVVideoAverageBitRateKey: Int(rate)]
            if isDeep { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
            settings[AVVideoCodecKey] = isHEVC ? AVVideoCodecType.hevc : .h264
            settings[AVVideoCompressionPropertiesKey] = compression
            pixelFormat = isDeep
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
        return OutputFormat(settings: settings, transform: transform, pixelFormat: pixelFormat,
                            timescale: timescale, bitsPerSecond: rate,
                            bytesPerFrame: width * height * bytesPerPixel(pixelFormat))
    }

    /// Rounded up: this only bounds memory.
    private static func bytesPerPixel(_ format: OSType) -> Int {
        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: return 2
        case kCVPixelFormatType_4444AYpCbCr16: return 8
        default: return 4
        }
    }

    private static func bitDepth(_ format: CMFormatDescription) -> Int {
        CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int ?? 8
    }

    private static func fourCC(_ code: FourCharCode) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }

    /// Only values the writer knows: it raises an exception on any other.
    private static func colorProperties(_ format: CMFormatDescription) -> [String: Any]? {
        func value(_ key: CFString, among known: [String]) -> String? {
            (CMFormatDescriptionGetExtension(format, extensionKey: key) as? String).flatMap { known.contains($0) ? $0 : nil }
        }
        guard let primaries = value(kCMFormatDescriptionExtension_ColorPrimaries, among: [
            AVVideoColorPrimaries_ITU_R_709_2, AVVideoColorPrimaries_SMPTE_C,
            AVVideoColorPrimaries_P3_D65, AVVideoColorPrimaries_ITU_R_2020]),
            let transfer = value(kCMFormatDescriptionExtension_TransferFunction, among: [
                AVVideoTransferFunction_ITU_R_709_2, AVVideoTransferFunction_SMPTE_ST_2084_PQ,
                AVVideoTransferFunction_ITU_R_2100_HLG]),
            let matrix = value(kCMFormatDescriptionExtension_YCbCrMatrix, among: [
                AVVideoYCbCrMatrix_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_601_4, AVVideoYCbCrMatrix_ITU_R_2020])
        else { return nil }
        return [AVVideoColorPrimariesKey: primaries, AVVideoTransferFunctionKey: transfer, AVVideoYCbCrMatrixKey: matrix]
    }
}
