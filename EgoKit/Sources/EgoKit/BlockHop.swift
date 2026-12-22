import Foundation

/// Block Hop: a ball climbs by bouncing from block to block. A red line rises from
/// below and takes the blocks it passes, blocks below the ball fade once it climbs,
/// spikes and spiked bars smash the ball, and stars shield it for a while.
///
/// The game runs in fixed ticks of 1/120 s and uses only +, -, *, / and comparisons on
/// doubles, so the game server can replay a run from its seed and the finger positions
/// and get exactly the same result. `services/presale-proxy/blockhop.js` in the main
/// repo is the same code; change both together and keep the shared test vector passing.
///
/// World units: the world is `width` wide and y grows upwards. A block's `y` is its top.
public struct BlockHop: Sendable {
    public static let tickRate = 120
    public static let dt = 1.0 / 120.0
    public static let width: Double = 360
    public static let ballRadius: Double = 11
    public static let gravity: Double = 1_900
    /// Speed after a bounce: the ball rises about 232 above the block.
    public static let bounceSpeed: Double = 940
    public static let maxSpeedX: Double = 470
    public static let blockHeight: Double = 12
    public static let barHeight: Double = 6
    /// Ticks before the red line starts to rise.
    public static let graceTicks = 180
    /// The red line is never further than this below the highest point reached.
    public static let maxLag: Double = 620
    /// Below the last block landed on by this much, the ball can't come back: every block under it has gone.
    public static let fallDepth: Double = 320
    public static let unitsPerMetre: Double = 30
    /// Ticks a block or bar below the ball takes to fade away.
    public static let fadeTicks = 54
    /// Ticks a star keeps spikes and bars from hurting the ball.
    public static let shieldTicks = 720
    public static let starRadius: Double = 13
    /// How much sideways speed is kept each tick with no finger down: e^(-5/120).
    static let drift = 0.9591894571091382
    /// How quickly the ball takes up the speed it's steered to, per tick.
    static let follow = 10.0 / 120.0

    public enum Kind: Equatable, Sendable {
        case plain
        /// Slides sideways and turns at the edges.
        case moving
        /// Gives one bounce, then falls apart.
        case crumbling
    }

    public struct Block: Equatable, Sendable, Identifiable {
        public let id: Int
        /// Centre.
        public var x: Double
        /// Top surface.
        public let y: Double
        public let w: Double
        public let kind: Kind
        public var vx: Double
        /// The spiked part, measured from the block's left edge.
        public let spikes: ClosedRange<Double>?
        /// The tick it started to fade on, once the ball climbed past it. A fading block holds nothing.
        public var fading: Int? = nil

        public var left: Double { x - w / 2 }
        public var right: Double { x + w / 2 }
    }

    /// A spiked bar: touching it from any side smashes the ball.
    public struct Bar: Equatable, Sendable, Identifiable {
        public let id: Int
        public let x0: Double
        public let x1: Double
        /// Centre line.
        public let y: Double
        public var fading: Int? = nil
    }

    /// A star: catching it shields the ball for a while.
    public struct Star: Equatable, Sendable, Identifiable {
        public let id: Int
        public let x: Double
        public let y: Double
    }

    public enum Death: Equatable, Sendable {
        case fell
        case spikes
        case bar
    }

    public enum Event: Equatable, Sendable {
        case bounce
        case crumble
        case star
        /// Spikes or a bar hit the ball while it was shielded.
        case shieldHit
        case died(Death)
    }

    public internal(set) var x: Double
    public internal(set) var y: Double
    public internal(set) var vx: Double = 0
    public internal(set) var vy: Double = BlockHop.bounceSpeed
    public internal(set) var blocks: [Block] = []
    public internal(set) var bars: [Bar] = []
    public internal(set) var stars: [Star] = []
    /// The rising red line.
    public private(set) var floor: Double = -80
    /// The highest the ball has been, which the red line follows.
    public private(set) var best: Double
    /// Where the ball was when it last bounced highest: the score.
    public private(set) var landed: Double
    public private(set) var ticks = 0
    /// The tick the shield runs out on.
    public private(set) var shieldUntil = 0
    public private(set) var death: Death?
    public var alive: Bool { death == nil }
    public var shielded: Bool { ticks < shieldUntil }
    /// Seconds of shield left.
    public var shieldLeft: Double { Double(max(0, shieldUntil - ticks)) / Double(Self.tickRate) }
    public var time: Double { Double(ticks) / Double(Self.tickRate) }

    private let start: Double
    private var rng: SplitMix64
    private var frontier: Double
    private var nextId = 0
    private var lastBlock: Block?
    private var lastStar = -Double.infinity

    public init(seed: UInt64) {
        rng = SplitMix64(seed: seed)
        let first = Block(id: 0, x: Self.width / 2, y: 40, w: 150, kind: .plain, vx: 0, spikes: nil)
        nextId = 1
        blocks = [first]
        lastBlock = first
        frontier = first.y
        x = first.x
        y = first.y + Self.ballRadius
        start = y
        best = y
        landed = y
        generate(upTo: best + 1_500)
    }

    /// Whole metres climbed.
    public var metres: Int { Self.metres(landed - start) }

    static func metres(_ climbed: Double) -> Int {
        climbed <= 0 ? 0 : Int((climbed / unitsPerMetre).rounded(.down))
    }

    /// How hard the climb is at this height, from 0 to 1.
    public static func difficulty(at height: Double) -> Double {
        min(1, max(0, height) / 6_000)
    }

    /// How fast the red line rises at this height, in world units a second. It tops out below
    /// what steady bouncing climbs at the hardest gaps, so there's no height nobody can pass.
    public static let maxRise: Double = 110

    public static func riseSpeed(at height: Double) -> Double {
        min(maxRise, 40 + max(0, height) * 0.01)
    }

    /// Runs one tick. `target` is where the finger steers the ball to, in whole world units, or nil.
    @discardableResult
    public mutating func tick(target: Int?) -> [Event] {
        guard alive else { return [] }
        let r = Self.ballRadius
        let dt = Self.dt
        var events: [Event] = []

        for i in blocks.indices where blocks[i].kind == .moving {
            blocks[i].x = blocks[i].x + blocks[i].vx * dt
            if blocks[i].x - blocks[i].w / 2 < 0 {
                blocks[i].x = blocks[i].w / 2
                blocks[i].vx = abs(blocks[i].vx)
            }
            if blocks[i].x + blocks[i].w / 2 > Self.width {
                blocks[i].x = Self.width - blocks[i].w / 2
                blocks[i].vx = -abs(blocks[i].vx)
            }
        }

        if let target {
            let t = Double(max(0, min(Int(Self.width), target)))
            let wanted = max(-Self.maxSpeedX, min(Self.maxSpeedX, (t - x) * 6))
            vx = vx + (wanted - vx) * Self.follow
        } else {
            vx = vx * Self.drift
        }
        x = x + vx * dt
        if x < r { x = r; vx = 0 }
        if x > Self.width - r { x = Self.width - r; vx = 0 }

        let before = y - r
        vy = vy - Self.gravity * dt
        y = y + vy * dt
        let after = y - r

        if vy < 0, let i = blocks.firstIndex(where: { $0.fading == nil && before >= $0.y && after <= $0.y && abs(x - $0.x) <= $0.w / 2 + r * 0.5 }) {
            let b = blocks[i]
            var smashed = false
            if let spikes = b.spikes {
                let at = x - (b.x - b.w / 2)
                if at >= spikes.lowerBound - r * 0.4 && at <= spikes.upperBound + r * 0.4 {
                    if shielded { events.append(.shieldHit) } else { smashed = true }
                }
            }
            if smashed {
                death = .spikes
                events.append(.died(.spikes))
                ticks += 1
                return events
            }
            y = b.y + r
            vy = Self.bounceSpeed
            landed = max(landed, y)
            events.append(.bounce)
            if b.kind == .crumbling {
                blocks[i].fading = ticks
                events.append(.crumble)
            }
            // Everything below the block the ball stands on fades: there's no going back down.
            for j in blocks.indices where blocks[j].y < b.y - 1 && blocks[j].fading == nil {
                blocks[j].fading = ticks
            }
            for j in bars.indices where bars[j].y < b.y && bars[j].fading == nil {
                bars[j].fading = ticks
            }
        }

        for i in bars.indices where bars[i].fading == nil && hits(bars[i]) {
            if shielded {
                bars[i].fading = ticks
                events.append(.shieldHit)
            } else {
                death = .bar
                events.append(.died(.bar))
                ticks += 1
                return events
            }
        }

        if let i = stars.firstIndex(where: { s in
            let dx = s.x - x
            let dy = s.y - y
            return dx * dx + dy * dy < (r + Self.starRadius) * (r + Self.starRadius)
        }) {
            stars.remove(at: i)
            shieldUntil = max(shieldUntil, ticks) + Self.shieldTicks
            events.append(.star)
        }

        best = max(best, y)
        if ticks >= Self.graceTicks {
            floor = floor + Self.riseSpeed(at: best - start) * dt
        }
        floor = max(floor, best - Self.maxLag)

        let gone = ticks - Self.fadeTicks
        blocks.removeAll { $0.y < floor - 20 || ($0.fading.map { $0 < gone } ?? false) }
        bars.removeAll { $0.y < floor - 20 || ($0.fading.map { $0 < gone } ?? false) }
        stars.removeAll { $0.y < floor - 20 }

        if y < floor - r || y < landed - Self.fallDepth {
            death = .fell
            events.append(.died(.fell))
            ticks += 1
            return events
        }
        generate(upTo: best + 1_500)
        ticks += 1
        return events
    }

    /// Gives the ball a shield, as a star does.
    mutating func shield(forTicks n: Int) {
        shieldUntil = max(shieldUntil, ticks) + n
    }

    private func hits(_ bar: Bar) -> Bool {
        let r = Self.ballRadius
        let nx = max(bar.x0, min(bar.x1, x))
        let ny = max(bar.y - Self.barHeight / 2, min(bar.y + Self.barHeight / 2, y))
        let dx = x - nx
        let dy = y - ny
        return dx * dx + dy * dy < r * r * 0.8
    }

    mutating func generate(upTo top: Double) {
        while frontier < top {
            let below = lastBlock
            let height = frontier - start
            let d = Self.difficulty(at: height)
            let gap = rng.double(72 + 34 * d, 112 + 48 * d)
            let y = frontier + gap
            let w = max(52, rng.double(66 - 14 * d, 108 - 26 * d))
            let x = rng.double(w / 2 + 4, Self.width - w / 2 - 4)
            var kind = Kind.plain
            let roll = rng.double(0, 1)
            if height > 300 && roll < 0.08 + 0.27 * d {
                kind = .moving
            } else if height > 1_200 && roll < 0.20 + 0.32 * d {
                kind = .crumbling
            }
            var spikes: ClosedRange<Double>?
            if height > 500 && w >= 70 && kind != .crumbling {
                if rng.double(0, 1) < 0.12 + 0.26 * d {
                    let length = w * rng.double(0.3, 0.48)
                    spikes = rng.double(0, 1) < 0.5 ? 0...length : (w - length)...w
                }
            }
            let sign: Double = rng.double(0, 1) < 0.5 ? -1 : 1
            let speed = (40 + 90 * d) * sign
            let block = Block(id: nextId, x: x, y: y, w: w, kind: kind, vx: kind == .moving ? speed : 0, spikes: spikes)
            nextId += 1
            if let below, height > 900 {
                if rng.double(0, 1) < 0.10 + 0.22 * d {
                    addBar(between: below, and: block, gap: gap)
                }
            }
            blocks.append(block)
            lastBlock = block
            frontier = y
            if height > 400 && height - lastStar > 700 {
                if rng.double(0, 1) < 0.09 {
                    stars.append(Star(id: nextId, x: x, y: y + 75))
                    nextId += 1
                    lastStar = height
                }
            }
        }
    }

    /// Puts a spiked bar halfway between two blocks, clear of the columns above both,
    /// so the way up always stays open.
    private mutating func addBar(between low: Block, and high: Block, gap: Double) {
        // A moving block can slide under a bar, and every bounce on it would hit the bar.
        if low.kind == .moving || high.kind == .moving { return }
        let pad = Self.ballRadius * 2 + 12
        var a = (low.x - low.w / 2 - pad, low.x + low.w / 2 + pad)
        var b = (high.x - high.w / 2 - pad, high.x + high.w / 2 + pad)
        if b.0 < a.0 { swap(&a, &b) }
        var free: [(Double, Double)] = []
        var cursor = 0.0
        for span in [a, b] {
            if span.0 > cursor { free.append((cursor, span.0)) }
            cursor = max(cursor, span.1)
        }
        if cursor < Self.width { free.append((cursor, Self.width)) }
        var room: (Double, Double)?
        for f in free where room == nil || f.1 - f.0 > room!.1 - room!.0 {
            room = f
        }
        guard let room, room.1 - room.0 >= 70 else { return }
        let length = min(room.1 - room.0, rng.double(70, 150))
        let x0 = rng.double(room.0, room.1 - length)
        bars.append(Bar(id: nextId, x0: x0, x1: x0 + length, y: low.y + gap * rng.double(0.4, 0.6)))
        nextId += 1
    }
}

/// A small, fast random source that gives the same numbers for the same seed, here and on the game server.
public struct SplitMix64: Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A number from `low` up to `high`.
    public mutating func double(_ low: Double, _ high: Double) -> Double {
        let unit = Double(next() >> 11) / 9_007_199_254_740_992
        return low + (high - low) * unit
    }

    public mutating func double(in range: ClosedRange<Double>) -> Double {
        double(range.lowerBound, range.upperBound)
    }
}

/// The finger's targets, one per tick, run-length encoded as [target, count] pairs, -1 for no finger.
public struct HopInputs: Sendable, Equatable {
    public private(set) var runs: [[Int]] = []
    public private(set) var ticks = 0

    public init() {}

    public mutating func add(_ target: Int?) {
        let t = target ?? -1
        ticks += 1
        if let last = runs.last, last[0] == t {
            runs[runs.count - 1][1] += 1
        } else {
            runs.append([t, 1])
        }
    }

    /// The runs as bytes in base64, as the game server takes them: for each run the target + 1
    /// as two bytes, little end first (0 is no finger), then the count in 7-bit groups, low first.
    public var packed: String {
        var out = Data()
        for pair in runs {
            let t = UInt16(pair[0] + 1)
            out.append(UInt8(t & 0xFF))
            out.append(UInt8(t >> 8))
            var c = UInt(pair[1])
            while c >= 0x80 {
                out.append(UInt8(c & 0x7F) | 0x80)
                c >>= 7
            }
            out.append(UInt8(c))
        }
        return out.base64EncodedString()
    }

    public static func unpack(_ text: String) -> [[Int]]? {
        guard let data = Data(base64Encoded: text) else { return nil }
        let b = [UInt8](data)
        var out: [[Int]] = []
        var i = 0
        while i < b.count {
            guard i + 2 < b.count else { return nil }
            let t = Int(b[i]) | Int(b[i + 1]) << 8
            i += 2
            var c = 0
            var shift = 0
            while true {
                guard i < b.count, shift < 35 else { return nil }
                c |= Int(b[i] & 0x7F) << shift
                i += 1
                if b[i - 1] & 0x80 == 0 { break }
                shift += 7
            }
            out.append([t - 1, c])
        }
        return out
    }

    /// Plays a run from its seed and inputs, as the game server does.
    public static func replay(seed: UInt64, runs: [[Int]]) -> BlockHop {
        var g = BlockHop(seed: seed)
        for pair in runs where pair.count == 2 {
            for _ in 0..<max(0, pair[1]) {
                guard g.alive else { return g }
                g.tick(target: pair[0] < 0 ? nil : pair[0])
            }
        }
        return g
    }
}
