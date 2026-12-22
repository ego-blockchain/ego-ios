import XCTest
@testable import EgoKit

final class BlockHopTests: XCTestCase {
    private let view = 700.0

    private func world(_ seed: UInt64, to top: Double = 20_000) -> BlockHop {
        var g = BlockHop(seed: seed)
        g.generate(upTo: top)
        return g
    }

    func testTheSameSeedBuildsTheSameClimb() {
        XCTAssertEqual(world(7).blocks, world(7).blocks)
        XCTAssertEqual(world(7).bars, world(7).bars)
        XCTAssertNotEqual(world(7).blocks, world(8).blocks)
    }

    func testEveryBlockCanBeReachedFromTheOneBelow() {
        let jump = BlockHop.bounceSpeed * BlockHop.bounceSpeed / (2 * BlockHop.gravity)
        for seed in 1...20 as ClosedRange<UInt64> {
            let ys = world(seed).blocks.map(\.y)
            for (a, b) in zip(ys, ys.dropFirst()) {
                XCTAssertLessThan(b - a, jump - 30, "seed \(seed)")
            }
        }
    }

    func testBlocksStayInsideTheWorld() {
        for seed in 1...20 as ClosedRange<UInt64> {
            for b in world(seed).blocks {
                XCTAssertGreaterThanOrEqual(b.left, 0)
                XCTAssertLessThanOrEqual(b.right, BlockHop.width)
            }
        }
    }

    func testSpikesLeaveHalfOfTheBlockSafe() {
        var spiked = 0
        for seed in 1...20 as ClosedRange<UInt64> {
            for b in world(seed).blocks {
                guard let s = b.spikes else { continue }
                spiked += 1
                XCTAssertLessThanOrEqual(s.upperBound - s.lowerBound, b.w * 0.5)
                XCTAssertTrue(s.lowerBound == 0 || s.upperBound == b.w)
            }
        }
        XCTAssertGreaterThan(spiked, 0)
    }

    func testBarsNeverCoverTheWayBetweenTheirBlocks() {
        var bars = 0
        for seed in 1...20 as ClosedRange<UInt64> {
            let g = world(seed)
            let blocks = g.blocks.sorted { $0.y < $1.y }
            for bar in g.bars {
                bars += 1
                guard let low = blocks.last(where: { $0.y < bar.y }), let high = blocks.first(where: { $0.y > bar.y }) else {
                    return XCTFail("a bar with no block on one side")
                }
                XCTAssertNotEqual(low.kind, .moving)
                XCTAssertNotEqual(high.kind, .moving)
                for b in [low, high] {
                    XCTAssertTrue(bar.x1 <= b.left - BlockHop.ballRadius * 2 || bar.x0 >= b.right + BlockHop.ballRadius * 2, "seed \(seed)")
                }
                XCTAssertGreaterThanOrEqual(bar.x0, 0)
                XCTAssertLessThanOrEqual(bar.x1, BlockHop.width)
            }
        }
        XCTAssertGreaterThan(bars, 0)
    }

    func testTheBallBouncesOnTheFirstBlock() {
        var g = BlockHop(seed: 1)
        var bounces = 0
        for _ in 0..<120 {
            bounces += g.step(dt: 1.0 / 60, targetX: nil, viewHeight: view).filter { $0 == .bounce }.count
        }
        XCTAssertTrue(g.alive)
        XCTAssertGreaterThan(bounces, 0)
    }

    func testStandingStillLetsTheRedLineTakeTheBall() {
        var g = BlockHop(seed: 1)
        var died: BlockHop.Death?
        for _ in 0..<(60 * 20) {
            for case .died(let why) in g.step(dt: 1.0 / 60, targetX: BlockHop.width / 2, viewHeight: view) { died = why }
            if !g.alive { break }
        }
        XCTAssertFalse(g.alive)
        XCTAssertNotNil(died)
    }

    func testTheScoreCountsOnlyBlocksLandedOn() {
        var g = BlockHop(seed: 1)
        // Up to the top of the first bounce, off to the side where nothing is above.
        for _ in 0..<20 { g.step(dt: 1.0 / 60, targetX: nil, viewHeight: view) }
        XCTAssertGreaterThan(g.best, 40 + BlockHop.ballRadius + 100)
        XCTAssertEqual(g.metres, 0)
    }

    /// Steers for the lowest block above the one the ball last bounced on.
    private func climb(_ g: inout BlockHop, frames: Int, check: (BlockHop) -> Void) {
        for _ in 0..<frames {
            let next = g.blocks.filter { $0.fading == nil && $0.y > g.landed - BlockHop.ballRadius + 1 && $0.spikes == nil }
                .min { $0.y < $1.y }
            g.step(dt: 1.0 / 60, targetX: next?.x, viewHeight: view)
            if !g.alive { return }
            check(g)
        }
    }

    func testBlocksBelowTheBallFadeOnceItClimbs() {
        var g = BlockHop(seed: 3)
        var sawFading = false
        climb(&g, frames: 60 * 8) { g in
            let standing = g.landed - BlockHop.ballRadius
            for b in g.blocks where b.y < standing - 1 {
                XCTAssertNotNil(b.fading, "a block below the ball still holds")
                sawFading = true
            }
        }
        XCTAssertGreaterThan(g.metres, 0)
        XCTAssertTrue(sawFading)
    }

    func testFadedBlocksAreGoneSoonAfter() {
        var g = BlockHop(seed: 3)
        climb(&g, frames: 60 * 8) { g in
            for b in g.blocks {
                if let f = b.fading { XCTAssertLessThanOrEqual(g.time - f, BlockHop.fadeTime + 1.0 / 30) }
            }
        }
    }

    func testTheRedLineRisesFasterHigherUp() {
        XCTAssertLessThan(BlockHop.riseSpeed(at: 0), BlockHop.riseSpeed(at: 3_000))
        XCTAssertEqual(BlockHop.riseSpeed(at: 1_000_000), 170)
    }
}
