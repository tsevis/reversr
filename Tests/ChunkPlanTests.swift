import XCTest

final class ChunkPlanTests: XCTestCase {
    /// Catches: a plan that skips or repeats frames, overruns memory, or ignores keyframes (slow on long videos).
    func testChunksCoverEveryFrameOnceAndPreferKeyframes() {
        let isSync = (0..<100).map { [0, 10, 20, 70].contains($0) }
        let chunks = ChunkPlan.chunks(isSync: isSync, maxFrames: 25)
        XCTAssertEqual(chunks, [0..<20, 20..<45, 45..<70, 70..<95, 95..<100])
    }
}
