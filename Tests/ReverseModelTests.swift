import XCTest

@MainActor
final class ReverseModelTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws { folder = try Fixture.directory() }
    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    private func movie(_ path: String, frames: Int = 3) async throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await Fixture.movie(at: url, times: (0..<frames).map { Double($0) / 30 }, end: Double(frames) / 30)
        return url
    }

    private func finish(_ model: ReverseModel) async throws {
        while model.isWorking { try await Task.sleep(nanoseconds: 5_000_000) }
    }

    /// Catches: one bad file ends the batch, and the videos after it are silently not made.
    func testABadFileDoesNotStopTheRest() async throws {
        let bad = folder.appendingPathComponent("bad.mov")
        try Data("not a movie".utf8).write(to: bad)
        let good = try await movie("good.mov")
        let model = ReverseModel()
        model.start([bad, good], to: .folder(folder))
        try await finish(model)
        XCTAssertEqual(model.outputs.map(\.lastPathComponent), ["good-reversed.mov"])
        guard case .failed = model.items[0].state else { return XCTFail("the bad file was not reported") }
    }

    /// Catches: videos of the same name, or an older result, overwrite each other.
    func testNothingInTheFolderIsReplaced() async throws {
        let inputs = [try await movie("a/clip.mov"), try await movie("b/clip.mov")]
        let older = folder.appendingPathComponent("clip-reversed.mov")
        try Data("older".utf8).write(to: older)
        let model = ReverseModel()
        model.start(inputs, to: .folder(folder))
        try await finish(model)
        XCTAssertEqual(try Data(contentsOf: older), Data("older".utf8))
        XCTAssertEqual(model.outputs.map(\.lastPathComponent), ["clip-reversed 2.mov", "clip-reversed 3.mov"])
    }

    /// Catches: Cancel stops only the video under way and goes on with the next.
    func testCancelStopsTheWholeBatch() async throws {
        let inputs = [try await movie("one.mov", frames: 300), try await movie("two.mov")]
        let model = ReverseModel()
        model.start(inputs, to: .folder(folder))
        await model.cancelAndWait()
        XCTAssertFalse(model.isWorking)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["one.mov", "two.mov"])
    }
}
