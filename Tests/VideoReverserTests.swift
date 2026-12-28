import AVFoundation
import XCTest

final class VideoReverserTests: XCTestCase {
    private var folder: URL!
    private var source: URL { folder.appendingPathComponent("in.mov") }
    private var result: URL { folder.appendingPathComponent("out.mov") }

    override func setUpWithError() throws { folder = try Fixture.directory() }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func reverse(to output: URL? = nil) async throws {
        try await VideoReverser().reverse(input: source, output: output ?? result) { _ in }
    }

    /// Catches: saving over the original destroys it.
    func testRefusesToOverwriteTheOriginal() async throws {
        try await Fixture.movie(at: source, times: [0, 0.1, 0.2], end: 0.3)
        let before = try Data(contentsOf: source)
        let alias = folder.appendingPathComponent("alias.mov")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
        for output in [source, alias] {
            do {
                try await reverse(to: output)
                XCTFail("wrote over the original")
            } catch {}
            XCTAssertEqual(try? Data(contentsOf: source), before)
        }
    }

    /// Catches: a run that is stopped halfway destroys the file it was going to replace, or leaves debris.
    func testCancellingKeepsTheFileBeingReplaced() async throws {
        try await Fixture.movie(at: source, times: (0..<300).map { Double($0) / 30 }, end: 10)
        let previous = Data("previous".utf8)
        try previous.write(to: result)
        let (started, signal) = AsyncStream<Void>.makeStream()
        let task = Task { [source, result] in
            try await VideoReverser().reverse(input: source, output: result) { _ in signal.yield() }
        }
        for await _ in started { break }
        task.cancel()
        do {
            try await task.value
            XCTFail("cancelling did nothing")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertEqual(try? Data(contentsOf: result), previous)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["in.mov", "out.mov"])
    }

    /// Catches: AAC has no 96 kHz, and asking for it raises an exception that kills the app.
    func testAcceptsStudioSampleRates() async throws {
        try await Fixture.movie(at: source, times: [0, 0.5], end: 1,
                                sound: .init(sampleRate: 96_000, duration: 1, toneEnd: 0.25))
        try await reverse()
        let loud = try await Fixture.loudSpan(of: result)
        XCTAssertEqual(try XCTUnwrap(loud).lowerBound, 0.75, accuracy: 0.03)
    }

    /// Catches: sound shorter than the picture slides to the start instead of staying with its frames.
    func testShortSoundStaysWithItsFrames() async throws {
        try await Fixture.movie(at: source, times: (0..<20).map { Double($0) / 10 }, end: 2,
                                sound: .init(duration: 1, toneEnd: 0.25))
        try await reverse()
        let measured = try await Fixture.loudSpan(of: result)
        let loud = try XCTUnwrap(measured)
        XCTAssertEqual(loud.lowerBound, 1.75, accuracy: 0.03)
        XCTAssertEqual(loud.upperBound, 2, accuracy: 0.03)
    }

    /// Catches: with uneven frame timing, each frame gets another frame's duration.
    func testUnevenFramesKeepTheirOwnDurations() async throws {
        try await Fixture.movie(at: source, times: [0, 0.1, 0.2, 1.2], end: 1.3)
        try await reverse()
        let frames = try await Fixture.frames(of: result)
        XCTAssertEqual(frames.count, 4)
        for (frame, expected) in zip(frames, [0, 0.1, 1.1, 1.2]) {
            XCTAssertEqual(frame.time, expected, accuracy: 0.005)
        }
        XCTAssertEqual(frames.map(\.level), frames.map(\.level).sorted(by: >))
    }

    /// Catches: a damaged file that claims an absurd length fills the disk with silence, or overflows.
    func testRefusesAbsurdLengths() async throws {
        try await Fixture.movie(at: source, times: [0, 1_000_000], end: 1_000_001)
        do {
            try await reverse()
            XCTFail("accepted a video of eleven days")
        } catch {}
    }

    /// Catches: 10-bit (HDR) pictures are flattened to 8 bits.
    func testTenBitStaysTenBit() async throws {
        try await Fixture.movie(at: source, times: [0, 0.1, 0.2], end: 0.3, tenBit: true)
        try await reverse()
        let track = try await AVURLAsset(url: result).loadTracks(withMediaType: .video)[0]
        let format = try await track.load(.formatDescriptions)[0]
        let depth = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent)
        XCTAssertEqual(depth as? Int, 10)
    }
}
