import XCTest
@testable import EgoKit

final class BlockHopTests: XCTestCase {
    private func world(_ seed: UInt64, to top: Double = 20_000) -> BlockHop {
        var g = BlockHop(seed: seed)
        g.generate(upTo: top)
        return g
    }

    /// Steers for the lowest safe block above the one the ball last bounced on, in whole units.
    static func bot(_ g: BlockHop) -> Int? {
        let next = g.blocks.filter { $0.fading == nil && $0.y > g.landed - BlockHop.ballRadius + 1 && $0.spikes == nil }
            .min { $0.y < $1.y }
        return next.map { Int($0.x.rounded()) }
    }

    /// Plays with the bot until the ball dies or `limit` ticks pass, recording the inputs.
    static func botRun(seed: UInt64, limit: Int = 120 * 90) -> (BlockHop, HopInputs) {
        var g = BlockHop(seed: seed)
        var inputs = HopInputs()
        while g.alive && g.ticks < limit {
            let t = bot(g)
            inputs.add(t)
            g.tick(target: t)
        }
        return (g, inputs)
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

    func testStarsTurnUpOnTheWay() {
        for seed in 1...10 as ClosedRange<UInt64> {
            let g = world(seed)
            XCTAssertFalse(g.stars.isEmpty, "seed \(seed)")
            let ys = g.stars.map(\.y).sorted()
            for (a, b) in zip(ys, ys.dropFirst()) { XCTAssertGreaterThan(b - a, 600) }
        }
    }

    func testTheBallBouncesOnTheFirstBlock() {
        var g = BlockHop(seed: 1)
        var bounces = 0
        for _ in 0..<240 { bounces += g.tick(target: nil).filter { $0 == .bounce }.count }
        XCTAssertTrue(g.alive)
        XCTAssertGreaterThan(bounces, 0)
    }

    func testStandingStillLetsTheRedLineTakeTheBall() {
        var g = BlockHop(seed: 1)
        for _ in 0..<(120 * 30) where g.alive { g.tick(target: 0) }
        XCTAssertFalse(g.alive)
    }

    func testTheScoreCountsOnlyBlocksLandedOn() {
        var g = BlockHop(seed: 1)
        for _ in 0..<40 { g.tick(target: 0) }
        XCTAssertGreaterThan(g.best, 40 + BlockHop.ballRadius + 100)
        XCTAssertEqual(g.metres, 0)
    }

    func testTheBotClimbsAndOldBlocksFade() {
        var g = BlockHop(seed: 3)
        var sawFading = false
        for _ in 0..<(120 * 10) where g.alive {
            g.tick(target: Self.bot(g))
            for b in g.blocks where b.y < g.landed - BlockHop.ballRadius - 1 {
                XCTAssertNotNil(b.fading, "a block below the ball still holds")
                XCTAssertLessThanOrEqual(g.ticks - b.fading!, BlockHop.fadeTicks + 1)
                sawFading = true
            }
        }
        XCTAssertGreaterThan(g.metres, 0)
        XCTAssertTrue(sawFading)
    }

    func testFallingFarBelowTheLastBlockEndsTheRun() {
        var g = BlockHop(seed: 3)
        for _ in 0..<(120 * 4) where g.alive { g.tick(target: Self.bot(g)) }
        g.blocks = []
        g.stars = []
        for _ in 0..<120 where g.alive { g.tick(target: nil) }
        XCTAssertEqual(g.death, .fell)
    }

    /// The ball dropping onto a block that is spiked all along, with nothing else around.
    private func spikedDrop(shielded: Bool) -> (BlockHop, [BlockHop.Event]) {
        var g = BlockHop(seed: 1)
        g.blocks = [BlockHop.Block(id: 900, x: 180, y: 100, w: 100, kind: .plain, vx: 0, spikes: 0...100)]
        g.bars = []
        g.stars = []
        g.x = 180
        g.y = 160
        g.vy = 0
        if shielded { g.shield(forTicks: BlockHop.shieldTicks) }
        var events: [BlockHop.Event] = []
        for _ in 0..<60 { events += g.tick(target: nil) }
        return (g, events)
    }

    func testSpikesSmashTheBall() {
        let (g, events) = spikedDrop(shielded: false)
        XCTAssertEqual(g.death, .spikes)
        XCTAssertTrue(events.contains(.died(.spikes)))
    }

    func testAShieldedBallBouncesOffSpikes() {
        let (g, events) = spikedDrop(shielded: true)
        XCTAssertTrue(g.alive)
        XCTAssertTrue(events.contains(.shieldHit))
        XCTAssertTrue(events.contains(.bounce))
    }

    private func barDrop(shielded: Bool) -> (BlockHop, [BlockHop.Event]) {
        var g = BlockHop(seed: 1)
        g.blocks = []
        g.bars = [BlockHop.Bar(id: 901, x0: 150, x1: 210, y: 130)]
        g.stars = []
        g.x = 180
        g.y = 160
        g.vy = 0
        if shielded { g.shield(forTicks: BlockHop.shieldTicks) }
        var events: [BlockHop.Event] = []
        for _ in 0..<24 { events += g.tick(target: nil) }
        return (g, events)
    }

    func testABarSmashesTheBall() {
        XCTAssertEqual(barDrop(shielded: false).0.death, .bar)
    }

    func testAShieldedBallBreaksTheBar() {
        let (g, events) = barDrop(shielded: true)
        XCTAssertNotEqual(g.death, .bar)
        XCTAssertTrue(events.contains(.shieldHit))
    }

    func testCatchingAStarShields() {
        var g = BlockHop(seed: 1)
        g.stars = [BlockHop.Star(id: 902, x: g.x, y: g.y + 40)]
        var events: [BlockHop.Event] = []
        for _ in 0..<20 { events += g.tick(target: nil) }
        XCTAssertTrue(events.contains(.star))
        XCTAssertTrue(g.shielded)
        XCTAssertTrue(g.stars.isEmpty)
    }

    func testTheShieldRunsOut() {
        var g = BlockHop(seed: 1)
        g.shield(forTicks: 120)
        XCTAssertTrue(g.shielded)
        for _ in 0..<121 { g.tick(target: 180) }
        XCTAssertFalse(g.shielded)
    }

    func testTheRedLineRisesFasterHigherUp() {
        XCTAssertLessThan(BlockHop.riseSpeed(at: 0), BlockHop.riseSpeed(at: 3_000))
        XCTAssertEqual(BlockHop.riseSpeed(at: 1_000_000), BlockHop.maxRise)
    }

    /// At the hardest gaps, bouncing from block to block still climbs faster than the red line,
    /// so the climb has no top.
    func testTheClimbHasNoTop() {
        let a = BlockHop.gravity
        let v = BlockHop.bounceSpeed
        let gap = ((72 + 34.0) + (112 + 48.0)) / 2
        let time = (v + (v * v - 2 * a * gap).squareRoot()) / a
        XCTAssertGreaterThan(gap / time, BlockHop.maxRise * 1.3)
    }

    func testInputsAreKeptAsRuns() {
        var inputs = HopInputs()
        for t in [nil, nil, 10, 10, 10, nil, 360] as [Int?] { inputs.add(t) }
        XCTAssertEqual(inputs.runs, [[-1, 2], [10, 3], [-1, 1], [360, 1]])
        XCTAssertEqual(inputs.ticks, 7)
    }

    func testInputsPackIntoBytesAndBack() {
        var inputs = HopInputs()
        for t in [nil, nil, 10, 10, 10, nil, 360] as [Int?] { inputs.add(t) }
        for _ in 0..<300 { inputs.add(200) }
        // Target + 1 as two bytes, then the count in 7-bit groups.
        XCTAssertEqual(inputs.packed, Data([0, 0, 2, 11, 0, 3, 0, 0, 1, 105, 1, 1, 201, 0, 172, 2]).base64EncodedString())
        XCTAssertEqual(HopInputs.unpack(inputs.packed), inputs.runs)
        XCTAssertNil(HopInputs.unpack("not base64!"))
    }

    func testAReplayOfTheInputsGivesTheSameRun() {
        let (played, inputs) = Self.botRun(seed: 99)
        let again = HopInputs.replay(seed: 99, runs: inputs.runs)
        XCTAssertEqual(again.metres, played.metres)
        XCTAssertEqual(again.ticks, played.ticks)
        XCTAssertEqual(again.death, played.death)
        XCTAssertEqual(again.x, played.x)
        XCTAssertEqual(again.y, played.y)
    }

    /// The same run as `blockhop.test.js` on the game server: the two must agree to the last bit.
    func testTheSharedVectorMatchesTheGameServer() {
        let (g, inputs) = Self.botRun(seed: 0x00C0_FFEE_1234_5678)
        XCTAssertEqual(g.ticks, 2345)
        XCTAssertEqual(g.metres, 110)
        XCTAssertEqual(g.death, .bar)
        XCTAssertEqual(g.x, 268.64132963455387)
        XCTAssertEqual(g.y, 3564.884980050212)
        XCTAssertEqual(g.landed, 3377.926646716879)
        XCTAssertEqual(g.floor, 3003.2482460668166)
        XCTAssertEqual(inputs.runs.count, 135)
    }

    func testSplitMix64MatchesThePublishedOutputs() {
        var r = SplitMix64(seed: 0)
        XCTAssertEqual(r.next(), 0xE220_A839_7B1D_CDAF)
        XCTAssertEqual(r.next(), 0x6E78_9E6A_A1B9_65F4)
    }
}
